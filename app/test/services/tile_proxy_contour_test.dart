import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/map_style_sources.dart';
import 'package:wanderer/services/contour_tiles.dart';
import 'package:wanderer/services/contour_worker.dart';
import 'package:wanderer/services/elevation_loader.dart';
import 'package:wanderer/services/tile_proxy_server.dart';
import 'package:wanderer/util/map/contour_tile.dart';

import '../support/elevation_fixture.dart';
import '../support/vector_tile.dart';

const _secret = 'test-secret';
const _week = 'public, max-age=604800';
const _fiveMinutes = 'public, max-age=300';
const _protobuf = 'application/x-protobuf';

/// The elevation source of the tests, and how long it says a tile is good.
const _template = 'http://dem.test/{z}/{x}/{y}.png';
const _sourceCache = 'public, max-age=1234';

/// The middle one of the zoom 12 tiles the tests use.
const _x = 2140, _y = 1438;

/// Rises by 0.5 m per pixel to the east: 1050 m at the west edge of the middle
/// tile, 1306 m at its east edge.
double _height(int gx, int gy) => 1050 + 0.5 * (gx - _x * 512);

typedef _Reply = ({int status, HttpHeaders headers, Uint8List body});

/// Answers in place of the elevation source for the tile it is asked for.
typedef _Answer = FutureOr<void> Function(HttpResponse response, int x, int y);

/// Takes every connection that is not to this device, so that nothing reaches
/// the internet, and answers it as the elevation source.
class _Network extends HttpOverrides {
  _Network(this.pngs);

  final Map<(int, int, int), Uint8List> pngs;

  /// The path of every request.
  final requests = <String>[];

  /// What a tile gets instead of its image.
  _Answer? answer;

  /// `null` while there is no connection.
  HttpServer? source;

  /// The elevation tiles asked for, in order.
  List<(int, int)> get tiles => [
    for (final path in requests)
      if (path.split('/') case ['', '12', final x, final y])
        (int.parse(x), int.parse(y.split('.').first)),
  ];

  Future<void> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final path = request.uri.path;
      requests.add(path);
      final response = request.response;
      try {
        if (path == '/tilejson.json') {
          response.headers.contentType = ContentType.json;
          response.write('{"tiles": ["$_template"]}');
        } else if (path.split('/') case ['', '12', final x, final y]) {
          final column = int.parse(x), row = int.parse(y.split('.').first);
          await (answer ?? _image)(response, column, row);
        } else {
          response.statusCode = HttpStatus.notFound;
        }
        await response.close();
      } catch (_) {
        // The proxy hung up, as it does on an answer that is too big.
      }
    });
    source = server;
  }

  FutureOr<void> _image(HttpResponse response, int x, int y) {
    final png = pngs[(12, x, y)];
    if (png == null) {
      response.statusCode = HttpStatus.notFound;
      return null;
    }
    response.headers.contentType = ContentType('image', 'png');
    response.headers.set(HttpHeaders.cacheControlHeader, _sourceCache);
    response.add(png);
  }

  /// [_image] for the tiles an [answer] leaves alone.
  void image(HttpResponse response, int x, int y) => _image(response, x, y);

  Future<void> stop() async {
    await source?.close(force: true);
    source = null;
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..findProxy = ((_) => 'DIRECT')
        ..connectionFactory = (uri, _, _) {
          if (uri.host == '127.0.0.1') {
            return Socket.startConnect(uri.host, uri.port);
          }
          final server = source;
          if (server == null) {
            throw const SocketException('no connection');
          }
          return Socket.startConnect(InternetAddress.loopbackIPv4, server.port);
        };
}

void main() {
  late Directory folder;
  late String archive;
  late Map<(int, int, int), Uint8List> pngs;
  late _Network network;
  late FakeTileProxyData data;
  TileProxyServer? proxy;
  late HttpClient client;

  setUpAll(() async {
    folder = Directory.systemTemp.createTempSync('contour_proxy_test');
    pngs = {
      for (var x = _x - 2; x <= _x + 2; x++)
        for (var y = _y - 2; y <= _y + 2; y++)
          (12, x, y): await elevationPng(_height, x, y),
    };
    // The region has only the inner nine.
    archive = writePmtiles('${folder.path}/dem.pmtiles', {
      for (final MapEntry(key: (z, x, y), value: png) in pngs.entries)
        if ((x - _x).abs() <= 1 && (y - _y).abs() <= 1) (z, x, y): png,
    }).path;
  });
  tearDownAll(() => folder.deleteSync(recursive: true));

  setUp(() async {
    network = _Network(pngs);
    await network.start();
    HttpOverrides.global = network;
    client = HttpClient();
    data = FakeTileProxyData();
  });
  tearDown(() async {
    client.close(force: true);
    await proxy?.stop();
    proxy = null;
    await network.stop();
    HttpOverrides.global = null;
  });

  Future<void> serve({
    ContourWorker? worker,
    Duration? neighbourTimeout,
  }) async {
    proxy = await TileProxyServer.startForTest(
      data: data,
      secret: _secret,
      cacheRoot: folder.path,
      worker: worker,
      neighbourTimeout: neighbourTimeout,
    );
  }

  Future<_Reply> get(String path, {String? url}) async {
    final request = await client.getUrl(
      Uri.parse(url ?? '${proxy!.baseUrl}/$path'),
    );
    request.followRedirects = false;
    final response = await request.close();
    final body = BytesBuilder();
    await response.forEach(body.add);
    return (
      status: response.statusCode,
      headers: response.headers,
      body: body.takeBytes(),
    );
  }

  Future<_Reply> contour(int z, int x, int y, {String unit = 'metric'}) =>
      get('contour/$contourVersion/$unit/$z/$x/$y.pbf');

  String? cacheControl(_Reply reply) =>
      reply.headers.value(HttpHeaders.cacheControlHeader);

  Set<int> levels(_Reply reply) =>
      contourLines(reply.body).map((l) => l.ele).toSet();

  void useRegion() => data.regionList.add(
    elevationRegion(archive, x0: _x - 1, y0: _y - 1, x1: _x + 1, y1: _y + 1),
  );

  group('in a downloaded region', () {
    setUp(() async {
      useRegion();
      await serve();
    });

    test('contours come from the region, for a week', () async {
      final reply = await contour(12, _x, _y);

      expect(reply.status, 200);
      expect(reply.headers.contentType?.mimeType, _protobuf);
      expect(cacheControl(reply), _week);
      expect(levels(reply), {1200});
      expect(network.requests, isEmpty);
    });

    test('the deeper zooms and both units', () async {
      // The western half and quarter of the middle tile.
      final z13 = await contour(13, _x * 2, _y * 2);
      final z14 = await contour(14, _x * 4, _y * 4);
      final feet = await contour(12, _x, _y, unit: 'imperial');

      expect(levels(z13), {for (var m = 1080; m <= 1160; m += 40) m});
      expect(levels(z14), {for (var m = 1060; m <= 1100; m += 20) m});
      expect(cacheControl(z14), _week);
      expect(levels(feet), {4000});
      expect(network.requests, isEmpty);
    });

    test('offline at the edge: lines, for five minutes', () async {
      data.template = _template;
      await network.stop();
      final reply = await contour(12, _x - 1, _y);

      expect(reply.status, 200);
      expect(cacheControl(reply), _fiveMinutes);
      expect(levels(reply), {800, 1000});
    });

    test('the elevation route still answers from the region', () async {
      final reply = await get('dem/12/$_x/$_y.png');

      expect(reply.status, 200);
      expect(reply.headers.contentType?.mimeType, 'image/png');
      expect(cacheControl(reply), 'public, max-age=86400');
      expect(reply.body, pngs[(12, _x, _y)]);
    });
  });

  test('no region and no known source: try again later', () async {
    await serve();

    expect((await contour(12, _x, _y)).status, 503);
  });

  test('a wrong secret gets nothing', () async {
    useRegion();
    await serve();
    final base = proxy!.baseUrl;
    final url =
        '${base.substring(0, base.length - 1)}x/contour/$contourVersion/metric';

    expect((await get('', url: '$url/12/$_x/$_y.pbf')).status, 404);
  });

  test('requests that can never succeed', () async {
    useRegion();
    await serve();

    for (final path in [
      'contour/$contourVersion/metric/11/1070/719.pbf',
      'contour/$contourVersion/metric/15/17120/11504.pbf',
      'contour/$contourVersion/metric/12/4096/$_y.pbf',
      'contour/$contourVersion/metric/12/$_x/-1.pbf',
      'contour/$contourVersion/metric/12/a/$_y.pbf',
    ]) {
      expect((await get(path)).status, 400, reason: path);
    }
    for (final path in [
      'contour/$contourVersion/nautical/12/$_x/$_y.pbf',
      'contour/${contourVersion + 1}/metric/12/$_x/$_y.pbf',
      'contour/$contourVersion/12/$_x/$_y.pbf',
      'contour/metric/12/$_x/$_y.pbf',
    ]) {
      expect((await get(path)).status, 404, reason: path);
    }
  });

  test('without a worker only the contours fail', () async {
    useRegion();
    await serve(worker: ContourWorker()..close());

    expect((await contour(12, _x, _y)).status, 503);
    expect((await get('dem/12/$_x/$_y.png')).status, 200);
  });

  group('online', () {
    Future<_Reply> dem(int z, int x, int y) => get('dem/$z/$x/$y.png');

    Future<void> online({Duration? neighbourTimeout}) {
      data.template = _template;
      return serve(neighbourTimeout: neighbourTimeout);
    }

    /// The 25 elevation tiles the nine middle contour tiles need.
    final around = {
      for (var x = _x - 2; x <= _x + 2; x++)
        for (var y = _y - 2; y <= _y + 2; y++) (x, y),
    };
    List<Future<_Reply>> nine() => [
      for (var x = _x - 1; x <= _x + 1; x++)
        for (var y = _y - 1; y <= _y + 1; y++) contour(12, x, y),
    ];

    test('shading and contours load every elevation tile once', () async {
      await online();

      final replies = await Future.wait([dem(12, _x, _y), ...nine()]);

      final shading = replies.first;
      expect(shading.status, 200);
      expect(shading.body, pngs[(12, _x, _y)]);
      expect(shading.headers.contentType?.mimeType, 'image/png');
      expect(cacheControl(shading), _sourceCache);
      for (final reply in replies.skip(1)) {
        expect(reply.status, 200);
        expect(cacheControl(reply), _week);
      }
      expect(levels(replies[5]), {1200});
      expect(network.tiles, hasLength(around.length));
      expect(network.tiles.toSet(), around);

      // All of it again, and the deeper zooms: nothing more is loaded.
      await Future.wait([
        dem(12, _x, _y),
        ...nine(),
        contour(13, _x * 2 + 1, _y * 2),
        contour(14, _x * 4, _y * 4 + 3),
      ]);
      expect(network.tiles, hasLength(around.length));
    });

    test(
      'other elevation zooms and the base map are still redirected',
      () async {
        data.sources = const MapStyleSources(
          tileUrl: 'http://vector.test/{z}/{x}/{y}.pbf',
          glyphUrl: 'http://vector.test/{fontstack}/{range}.pbf',
          spriteUrl: 'http://vector.test/sprite',
        );
        await online();

        for (final (path, location) in [
          ('dem/11/1070/719.png', 'http://dem.test/11/1070/719.png'),
          ('dem/13/4280/2876.png', 'http://dem.test/13/4280/2876.png'),
          ('vector/12/$_x/$_y.pbf', 'http://vector.test/12/$_x/$_y.pbf'),
        ]) {
          final reply = await get(path);
          expect(reply.status, 302, reason: path);
          expect(reply.headers.value(HttpHeaders.locationHeader), location);
        }
        expect(network.requests, isEmpty);
      },
    );

    for (final status in [HttpStatus.notFound, HttpStatus.noContent]) {
      test('a source without the tile ($status) is asked once', () async {
        network.answer = (response, _, _) => response.statusCode = status;
        await online();

        final lines = await contour(12, _x, _y);
        expect(lines.status, 200);
        expect(lines.body, isEmpty);
        expect(cacheControl(lines), _week);
        expect((await dem(12, _x, _y)).status, 404);
        expect((await contour(14, _x * 4, _y * 4)).status, 200);
        expect(network.tiles, [(_x, _y)]);
      });
    }

    test('a neighbour the source does not have is no reason to wait', () async {
      network.answer = (response, x, y) => x == _x + 1
          ? response.statusCode = HttpStatus.notFound
          : network.image(response, x, y);
      await online();

      final reply = await contour(12, _x, _y);
      expect(reply.status, 200);
      expect(levels(reply), contains(1200));
      expect(cacheControl(reply), _week);
    });

    final failures = <String, _Answer?>{
      'no connection': null,
      'an error': (response, _, _) =>
          response.statusCode = HttpStatus.internalServerError,
      'too many requests': (response, _, _) =>
          response.statusCode = HttpStatus.tooManyRequests,
      'not an image': (response, _, _) {
        response.headers.contentType = ContentType.html;
        response.write('<html>sign in</html>');
      },
      'more than 4 MB': (response, _, _) {
        response.headers.contentType = ContentType('image', 'png');
        response.add(Uint8List(4 * 1024 * 1024 + 1));
      },
    };
    for (final MapEntry(key: name, value: answer) in failures.entries) {
      test('$name: to be tried again, nothing remembered', () async {
        final logged = <String>[];
        final print = debugPrint;
        debugPrint = (message, {wrapWidth}) => logged.add('$message');
        addTearDown(() => debugPrint = print);
        await online();
        if (answer == null) await network.stop();
        network.answer = answer;

        expect((await contour(12, _x, _y)).status, 503);
        final shading = await dem(12, _x, _y);
        expect(shading.status, 302);
        expect(
          shading.headers.value(HttpHeaders.locationHeader),
          'http://dem.test/12/$_x/$_y.png',
        );

        network.answer = null;
        if (answer == null) await network.start();
        final again = await contour(12, _x, _y);
        expect(again.status, 200);
        expect(levels(again), {1200});

        // Where the user is does not belong in the log.
        expect(logged, isNotEmpty);
        expect(logged.join(), isNot(anyOf(contains('$_x'), contains('$_y'))));
      });
    }

    test('an image that cannot be decoded is not kept', () async {
      network.answer = (response, _, _) {
        response.headers.contentType = ContentType('image', 'png');
        response.write('not a png after all');
      };
      await online();

      expect((await contour(12, _x, _y)).status, 503);
      network.answer = null;
      expect((await contour(12, _x, _y)).status, 200);
    });

    test('an image of another size is refused', () async {
      final small = await elevationPng(_height, _x, _y, size: 256);
      network.answer = (response, _, _) {
        response.headers.contentType = ContentType('image', 'png');
        response.add(small);
      };
      await online();

      expect((await contour(12, _x, _y)).status, 503);
    });

    test('a slow neighbour: five minutes now, a week later', () async {
      final arrival = Completer<void>();
      network.answer = (response, x, y) async {
        if ((x, y) == (_x + 1, _y)) await arrival.future;
        network.image(response, x, y);
      };
      await online(neighbourTimeout: const Duration(seconds: 1));

      final early = await contour(12, _x, _y);
      expect(early.status, 200);
      expect(levels(early), contains(1200));
      expect(cacheControl(early), _fiveMinutes);

      arrival.complete();
      final later = await contour(12, _x, _y);
      expect(cacheControl(later), _week);
      expect(network.tiles.where((t) => t == (_x + 1, _y)), hasLength(1));
    });

    test('at a region edge only the missing tiles are loaded', () async {
      useRegion();
      await online();

      final reply = await contour(12, _x - 1, _y);

      expect(reply.status, 200);
      expect(cacheControl(reply), _week);
      expect(network.tiles, hasLength(3));
      expect(network.tiles.toSet(), {
        for (var y = _y - 1; y <= _y + 1; y++) (_x - 2, y),
      });
    });

    test('an unknown source is looked up, once', () async {
      await serve();

      expect((await contour(12, _x, _y)).status, 503);
      expect(await data.saved.future, _template);
      expect(network.requests, ['/tilejson.json']);
    });
  });

  group('ElevationLoader', () {
    late ElevationLoader loader;
    setUp(() {
      network.answer = (response, _, _) {
        response.headers.contentType = ContentType('image', 'png');
        response.add(Uint8List(1000));
      };
      loader = ElevationLoader(maxBytes: 3000);
    });
    tearDown(() => loader.close());

    Future<ElevationTile> load(int x) =>
        loader.load(x, 0, 'http://dem.test/12/$x/0.png');

    test('keeps what was used last within its limit', () async {
      for (final x in [1, 2, 3, 1, 4]) {
        expect(await load(x), isA<ElevationFound>());
      }
      expect(network.tiles.map((t) => t.$1), [1, 2, 3, 4]);

      // 2 has not been used for the longest time.
      for (final x in [3, 1, 4]) {
        await load(x);
      }
      expect(network.tiles, hasLength(4));
      await load(2);
      expect(network.tiles, hasLength(5));
    });

    test('calls for the same tile at once share one request', () async {
      final tiles = await Future.wait([load(1), load(1), load(1)]);

      expect(tiles.toSet(), hasLength(1));
      expect(network.tiles, hasLength(1));
    });

    test('gives up a body that stalls, and frees its connection', () async {
      final hurried = ElevationLoader(timeout: const Duration(seconds: 1));
      addTearDown(hurried.close);
      final rest = Completer<void>();
      addTearDown(rest.complete);
      network.answer = (response, x, _) async {
        response.headers.contentType = ContentType('image', 'png');
        response.add(Uint8List(10));
        if (x > 8) return;
        await response.flush();
        await rest.future;
      };
      Future<ElevationTile> hurry(int x) =>
          hurried.load(x, 0, 'http://dem.test/12/$x/0.png');

      // As many as the loader has connections.
      final stalled = await Future.wait([
        for (var x = 1; x <= 8; x++) hurry(x),
      ]);
      expect(stalled, everyElement(isA<ElevationUnavailable>()));
      await Future<void>.delayed(const Duration(milliseconds: 500));

      expect(await hurry(9), isA<ElevationFound>());
    });

    test('a source without a cache header is good for a day', () async {
      final tile = await load(1) as ElevationFound;

      expect(tile.cacheControl, 'public, max-age=86400');
      expect(tile.contentType, 'image/png');
    });
  });
}
