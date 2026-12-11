import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pmtiles/pmtiles.dart';
import 'package:wanderer/services/world_archive_download.dart';

import 'archive_test_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final world = File('test/fixtures/pmtiles/world.pmtiles').readAsBytesSync();
  final small = File('test/fixtures/pmtiles/small.pmtiles').readAsBytesSync();

  late Directory directory;
  late ArchiveTestServer server;
  late String path;

  File part() => File('$path.part');
  File meta() => File('$path.part.json');
  File finished() => File(path);

  Future<int?> plenty(String _) async => 1 << 40;

  Future<WorldArchiveResult> run({
    CancelToken? token,
    Future<int?> Function(String path)? freeSpace,
    Duration idleTimeout = const Duration(seconds: 5),
    int maxBytes = 256 * 1024 * 1024,
    Dio? api,
  }) {
    return downloadWorldArchive(
      api ?? Dio(BaseOptions(baseUrl: '${server.serverUrl}/api/v1')),
      path,
      cancelToken: token ?? CancelToken(),
      freeSpace: freeSpace ?? plenty,
      idleTimeout: idleTimeout,
      maxBytes: maxBytes,
    );
  }

  /// Leaves a partial file of [bytes] bytes and its resume data behind.
  Future<void> interrupt(int bytes) async {
    server.dropAfter = bytes;
    expect(await run(), WorldArchiveResult.progressed);
    server.dropAfter = null;
    expect(part().lengthSync(), bytes);
    expect(meta().existsSync(), isTrue);
  }

  void expectNothingOnDisk() {
    expect(finished().existsSync(), isFalse);
    expect(part().existsSync(), isFalse);
    expect(meta().existsSync(), isFalse);
  }

  setUp(() async {
    HttpOverrides.global = null;
    directory = Directory.systemTemp.createTempSync('world_download_');
    path = p.join(directory.path, 'world', 'world.pmtiles');
    server = await ArchiveTestServer.start(Uint8List.fromList(world));
  });

  tearDown(() async {
    await server.close();
    directory.deleteSync(recursive: true);
  });

  test(
    'a plain download ends with the identical file and no leftovers',
    () async {
      expect(await run(), WorldArchiveResult.ready);
      expect(finished().readAsBytesSync(), world);
      expect(part().existsSync(), isFalse);
      expect(meta().existsSync(), isFalse);
      final request = server.requests.single;
      expect(request.header('accept-encoding'), 'identity');
      expect(request.header('range'), isNull);
    },
  );

  test('an existing file is left alone and nothing is requested', () async {
    finished()
      ..createSync(recursive: true)
      ..writeAsBytesSync(small);
    expect(await run(), WorldArchiveResult.ready);
    expect(finished().readAsBytesSync(), small);
    expect(server.requests, isEmpty);
  });

  group('resuming', () {
    test(
      'continues with Range and If-Range after a dropped connection',
      () async {
        await interrupt(600);

        expect(await run(), WorldArchiveResult.ready);

        final request = server.requests.last;
        expect(request.header('range'), 'bytes=600-');
        expect(request.header('if-range'), '"v1"');
        expect(finished().readAsBytesSync(), world);
        expect(part().existsSync(), isFalse);
        expect(meta().existsSync(), isFalse);
      },
    );

    test('fetches the whole new file when content and ETag changed', () async {
      await interrupt(600);
      server
        ..content = Uint8List.fromList(small)
        ..etag = '"v2"';

      expect(await run(), WorldArchiveResult.ready);

      expect(server.requests.last.header('range'), 'bytes=600-');
      expect(finished().readAsBytesSync(), small);
      expect(part().existsSync(), isFalse);
    });

    for (final (name, forced) in [
      ('another ETag', (start: null, total: null, etag: '"other"')),
      ('another total', (start: null, total: world.length + 5, etag: null)),
      ('another start', (start: 1, total: null, etag: null)),
    ]) {
      test('discards a 206 that ignored If-Range and has $name', () async {
        await interrupt(600);
        server.forcedPartial = forced;

        expect(await run(), WorldArchiveResult.notNow);

        expectNothingOnDisk();
      });
    }

    test('discards partial and resume data on 416', () async {
      await interrupt(600);
      server.fixedStatus = HttpStatus.requestedRangeNotSatisfiable;

      expect(await run(), WorldArchiveResult.notNow);

      expectNothingOnDisk();
    });

    for (final etag in ['W/"weak"', null]) {
      test('works with ETag $etag but cannot resume', () async {
        server.etag = etag;
        expect(await run(), WorldArchiveResult.ready);
        expect(finished().readAsBytesSync(), world);
        finished().deleteSync();

        server.dropAfter = 600;
        expect(await run(), WorldArchiveResult.notNow);
        expect(meta().existsSync(), isFalse);
        server.dropAfter = null;

        expect(await run(), WorldArchiveResult.ready);
        expect(server.requests.last.header('range'), isNull);
        expect(finished().readAsBytesSync(), world);
      });
    }

    test(
      'finishes a partial that is already complete without a request',
      () async {
        Directory(p.dirname(path)).createSync(recursive: true);
        part().writeAsBytesSync(world);
        meta().writeAsStringSync(
          jsonEncode({'etag': '"v1"', 'total': world.length}),
        );

        expect(await run(), WorldArchiveResult.ready);

        expect(server.requests, isEmpty);
        expect(finished().readAsBytesSync(), world);
        expect(meta().existsSync(), isFalse);
      },
    );

    test('a cancel does not throw a finished partial away', () async {
      Directory(p.dirname(path)).createSync(recursive: true);
      part().writeAsBytesSync(world);
      meta().writeAsStringSync(
        jsonEncode({'etag': '"v1"', 'total': world.length}),
      );
      final token = CancelToken()..cancel();

      expect(await run(token: token), WorldArchiveResult.ready);

      expect(finished().readAsBytesSync(), world);
    });

    test(
      'starts from zero when the partial is longer than the total',
      () async {
        Directory(p.dirname(path)).createSync(recursive: true);
        part().writeAsBytesSync([...world, 1, 2, 3]);
        meta().writeAsStringSync(
          jsonEncode({'etag': '"v1"', 'total': world.length}),
        );

        expect(await run(), WorldArchiveResult.ready);

        expect(server.requests.single.header('range'), isNull);
        expect(finished().readAsBytesSync(), world);
      },
    );

    test('starts from zero when the resume data is unreadable', () async {
      Directory(p.dirname(path)).createSync(recursive: true);
      part().writeAsBytesSync(world.sublist(0, 600));
      meta().writeAsStringSync('{not json');

      expect(await run(), WorldArchiveResult.ready);

      expect(server.requests.single.header('range'), isNull);
      expect(finished().readAsBytesSync(), world);
    });
  });

  group('time limits and cancel', () {
    test(
      'a stalled body ends after the waiting time and keeps the bytes',
      () async {
        server.stallAfter = 100;
        final stopwatch = Stopwatch()..start();

        final result = await run(
          idleTimeout: const Duration(milliseconds: 300),
        );

        expect(result, WorldArchiveResult.progressed);
        expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));
        expect(part().lengthSync(), 100);
        expect(finished().existsSync(), isFalse);
      },
    );

    test('headers without a body end after the waiting time', () async {
      server.headersOnly = true;
      final stopwatch = Stopwatch()..start();

      final result = await run(idleTimeout: const Duration(milliseconds: 300));

      expect(result, WorldArchiveResult.notNow);
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));
      expect(finished().existsSync(), isFalse);
    });

    test('a server that never answers ends after the waiting time', () async {
      server.silent = true;
      final stopwatch = Stopwatch()..start();

      final result = await run(idleTimeout: const Duration(milliseconds: 300));

      expect(result, WorldArchiveResult.notNow);
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));
      expectNothingOnDisk();
    });

    test(
      'a cancel returns promptly, keeps the partial and closes the connection',
      () async {
        server.stallAfter = 100;
        final token = CancelToken();
        final call = run(
          token: token,
          idleTimeout: const Duration(seconds: 30),
        );

        final deadline = DateTime.now().add(const Duration(seconds: 10));
        while (!(part().existsSync() && part().lengthSync() >= 100)) {
          if (DateTime.now().isAfter(deadline)) fail('no bytes arrived');
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        final stopwatch = Stopwatch()..start();
        token.cancel();
        final result = await call;

        expect(stopwatch.elapsed, lessThan(const Duration(seconds: 2)));
        expect(result, WorldArchiveResult.progressed);
        expect(part().lengthSync(), 100);
        expect(meta().existsSync(), isTrue);
        while (server.abortedResponses == 0) {
          if (DateTime.now().isAfter(deadline))
            fail('server never saw a close');
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      },
    );
  });

  group('answers that mean not now', () {
    for (final status in [401, 404, 500, 503]) {
      test('status $status changes nothing on disk', () async {
        await interrupt(600);
        server.fixedStatus = status;

        expect(await run(), WorldArchiveResult.notNow);

        expect(part().lengthSync(), 600);
        expect(meta().existsSync(), isTrue);
        expect(finished().existsSync(), isFalse);
      });
    }

    test('a refused connection leaves nothing on disk', () async {
      final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = closed.port;
      await closed.close();

      final result = await run(
        api: Dio(BaseOptions(baseUrl: 'http://127.0.0.1:$port/api/v1')),
      );

      expect(result, WorldArchiveResult.notNow);
      expectNothingOnDisk();
    });

    test('a compressed answer is refused', () async {
      server.contentEncoding = 'gzip';
      expect(await run(), WorldArchiveResult.notNow);
      expectNothingOnDisk();
    });

    test('an empty body with Content-Length 0 is refused', () async {
      server.content = Uint8List(0);
      expect(await run(), WorldArchiveResult.notNow);
      expectNothingOnDisk();
    });

    test('an empty body without Content-Length is refused', () async {
      server.content = Uint8List(0);
      server.sendContentLength = false;
      expect(await run(), WorldArchiveResult.notNow);
      expectNothingOnDisk();
    });

    test('a Wi-Fi login page with status 200 is refused', () async {
      server.content = Uint8List.fromList(utf8.encode('<html>log in</html>'));
      expect(await run(), WorldArchiveResult.notNow);
      expectNothingOnDisk();
    });
  });

  group('size limits', () {
    test(
      'an announced length above the limit is refused before the body',
      () async {
        server
          ..announcedLength = 1 << 30
          ..headersOnly = true;
        final stopwatch = Stopwatch()..start();

        final result = await run(idleTimeout: const Duration(seconds: 20));

        expect(result, WorldArchiveResult.notNow);
        expect(stopwatch.elapsed, lessThan(const Duration(seconds: 3)));
        expectNothingOnDisk();
      },
    );

    test('an announced length above a small limit is refused', () async {
      expect(await run(maxBytes: 1000), WorldArchiveResult.notNow);
      expectNothingOnDisk();
    });

    test('a body without Content-Length stops at the limit', () async {
      server.sendContentLength = false;
      expect(await run(maxBytes: 1000), WorldArchiveResult.notNow);
      expectNothingOnDisk();
    });

    test(
      'a body without Content-Length and within the limit is accepted',
      () async {
        server.sendContentLength = false;
        expect(await run(), WorldArchiveResult.ready);
        expect(finished().readAsBytesSync(), world);
      },
    );
  });

  group('free space', () {
    test('too little space refuses before anything is written', () async {
      expect(await run(freeSpace: (_) async => 100), WorldArchiveResult.notNow);
      expectNothingOnDisk();
    });

    test('unknown free space counts as too little', () async {
      expect(
        await run(freeSpace: (_) async => null),
        WorldArchiveResult.notNow,
      );
      expectNothingOnDisk();
    });

    test('an unknown length is checked against the size limit', () async {
      server.sendContentLength = false;
      final result = await run(
        freeSpace: (_) async => 100000,
        maxBytes: 1 << 20,
      );
      expect(result, WorldArchiveResult.notNow);
      expectNothingOnDisk();
    });

    test('a fresh download needs room for the whole file', () async {
      expect(
        await run(freeSpace: (_) async => 1500),
        WorldArchiveResult.notNow,
      );
      expectNothingOnDisk();
    });

    test('a resumed download needs room only for the rest', () async {
      await interrupt(1000);

      expect(await run(freeSpace: (_) async => 1500), WorldArchiveResult.ready);

      expect(finished().readAsBytesSync(), world);
    });
  });

  group('the check before the file gets its name', () {
    test('damaged tile data is deleted and reported as unusable', () async {
      final archive = await PmTilesArchive.fromFile(
        File('test/fixtures/pmtiles/world.pmtiles'),
      );
      final tileData = archive.header.tileDataOffset;
      await archive.close();
      final damaged = Uint8List.fromList(world)..[tileData + 30] ^= 0xff;
      server.content = damaged;

      expect(await run(), WorldArchiveResult.unusable);

      expectNothingOnDisk();
    });
  });
}
