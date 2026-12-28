import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pmtiles/pmtiles.dart' show ZXY;
import 'package:wanderer/entities/downloaded_tile_package_entity.dart';
import 'package:wanderer/entities/region_entity.dart';
import 'package:wanderer/models/map_style_sources.dart';
import 'package:wanderer/services/tile_proxy_server.dart';

// Real archives from test/fixtures/pmtiles behind a real proxy and real HTTP.
// Every decoded tile of an archive contains the archive's name, and the tiles
// each archive holds are:
//
//   tile (z,x,y)   world  small  large
//   0,0,0          yes    yes    yes
//   6,32,23        yes    yes    yes   (west of longitude 5.625)
//   6,33,23        yes    -      yes
//   6,34,23        yes    -      -
//   7,69,46        yes    -      -
//   8,129,93       -      yes    yes
//   8,133,93       -      -      yes

const _fixtures = 'test/fixtures/pmtiles';
const _vectorTemplate = 'https://tiles.example/{z}/{x}/{y}.pbf';
const _demTemplate = 'https://dem.example/{z}/{x}/{y}.png';

void main() {
  late Directory dir;
  TileProxyServer? proxy;

  setUp(() {
    HttpOverrides.global = null;
    dir = Directory.systemTemp.createTempSync('tile_proxy_order_');
  });

  tearDown(() async {
    await proxy?.stop();
    proxy = null;
    dir.deleteSync(recursive: true);
  });

  /// Copies the fixture [archive] to [name] in the temp directory and returns
  /// the new path.
  String copyOf(String archive, String name) {
    final target = p.join(dir.path, name);
    File('$_fixtures/$archive.pmtiles').copySync(target);
    return target;
  }

  RegionEntity region(
    String path,
    String archive, {
    required double minLon,
    required double maxLon,
    double minLat = 40,
    double maxLat = 46,
    DateTime? downloadedAt,
    bool dem = false,
  }) {
    final package = DownloadedTilePackageEntity(
      localFilePath: copyOf(archive, '$path.pmtiles'),
      downloadedAtUtc: downloadedAt,
    );
    final entity = RegionEntity(
      path: path,
      id: 'rec-$path',
      name: path,
      minLon: minLon,
      minLat: minLat,
      maxLon: maxLon,
      maxLat: maxLat,
    );
    if (dem) {
      entity.demPackage.target = package;
    } else {
      entity.vectorPackage.target = package;
    }
    return entity;
  }

  // Ends exactly at the west edge of tile 6/33/23.
  RegionEntity small({bool dem = false}) =>
      region('small', 'small', minLon: 0, maxLon: 5.625, dem: dem);
  RegionEntity large({bool dem = false}) => region(
    'large',
    'large',
    minLon: -10,
    maxLon: 20,
    minLat: 30,
    maxLat: 50,
    dem: dem,
  );

  // What the proxy reads as the operator's tile template; a test may change it
  // while the proxy runs.
  String? knownVectorTemplate;

  Future<TileProxyServer> start({
    List<RegionEntity> regions = const [],
    bool world = false,
    String? vectorTemplate = _vectorTemplate,
  }) async {
    final worldPath = p.join(dir.path, 'world.pmtiles');
    if (world) copyOf('world', 'world.pmtiles');
    knownVectorTemplate = vectorTemplate;
    return proxy = await TileProxyServer.startWith(
      secret: 'secret',
      cacheRoot: p.join(dir.path, 'map_cache'),
      worldArchivePath: worldPath,
      regions: () => regions,
      styleSources: () => knownVectorTemplate == null
          ? null
          : MapStyleSources(
              tileUrl: knownVectorTemplate!,
              glyphUrl: 'https://glyphs.example/{fontstack}/{range}.pbf',
              spriteUrl: 'https://sprites.example/sprite',
            ),
      demTemplate: () => _demTemplate,
    );
  }

  Future<({int status, String body, String? location})> get(String path) async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse('${proxy!.baseUrl}/$path'));
      request.followRedirects = false;
      final response = await request.close();
      final body = await response.fold<List<int>>(
        [],
        (all, chunk) => all..addAll(chunk),
      );
      return (
        status: response.statusCode,
        body: latin1.decode(body),
        location: response.headers.value(HttpHeaders.locationHeader),
      );
    } finally {
      client.close(force: true);
    }
  }

  group('tile order', () {
    test('the smallest region answers first', () async {
      await start(regions: [large(), small()], world: true);

      expect((await get('vector/6/32/23.pbf')).body, contains('small'));
      expect((await get('vector/8/129/93.pbf')).body, contains('small'));
    });

    test('inside a region its own tile is served at zoom 0 as well', () async {
      await start(regions: [large(), small()], world: true);

      final tile = await get('vector/0/0/0.pbf');

      expect(tile.status, HttpStatus.ok);
      expect(tile.body, contains('small'));
    });

    test(
      'a tile missing from the first region comes from the next one',
      () async {
        await start(regions: [small(), large()], world: true);

        // Region small ends at the edge of this tile, so both overlap it.
        final tile = await get('vector/6/33/23.pbf');

        expect(tile.status, HttpStatus.ok);
        expect(tile.body, contains('large'));
      },
    );

    test('a tile no region holds comes from the world archive', () async {
      await start(regions: [small(), large()], world: true);

      expect((await get('vector/6/34/23.pbf')).body, contains('world'));
    });

    test('a tile in the larger region only is served from it', () async {
      await start(regions: [small(), large()], world: true);

      expect((await get('vector/8/133/93.pbf')).body, contains('large'));
    });

    test('without a world archive the miss redirects upstream', () async {
      await start(regions: [small(), large()]);

      final tile = await get('vector/6/34/23.pbf');

      expect(tile.status, HttpStatus.found);
      expect(tile.location, 'https://tiles.example/6/34/23.pbf');
    });

    test(
      'without a world archive and without a template the miss is 503',
      () async {
        await start(regions: [small(), large()], vectorTemplate: null);

        expect(
          (await get('vector/6/34/23.pbf')).status,
          HttpStatus.serviceUnavailable,
        );
      },
    );

    test(
      'with no region only the world archive up to zoom 6 answers',
      () async {
        await start(world: true);

        final low = await get('vector/6/34/23.pbf');
        final high = await get('vector/7/69/46.pbf');

        expect(low.body, contains('world'));
        expect(high.status, HttpStatus.found);
        expect(high.location, 'https://tiles.example/7/69/46.pbf');
      },
    );

    test('a relief tile never comes from the world archive', () async {
      await start(regions: [small(), large()], world: true);

      final tile = await get('dem/6/34/23.png');

      expect(tile.status, HttpStatus.found);
      expect(tile.location, 'https://dem.example/6/34/23.png');
    });

    test('a relief tile comes from the relief package of a region', () async {
      await start(regions: [small(dem: true), large(dem: true)], world: true);

      expect((await get('dem/6/32/23.png')).body, contains('small'));
      expect((await get('dem/6/33/23.png')).body, contains('large'));
    });

    test(
      'a region file gone from disk hands over to the next candidate',
      () async {
        final first = small();
        await start(regions: [first, large()], world: true);
        expect((await get('vector/6/32/23.pbf')).body, contains('small'));

        File(first.vectorPackage.target!.localFilePath!).deleteSync();

        expect((await get('vector/6/32/23.pbf')).body, contains('large'));
      },
    );
  });

  group('damaged and changing archives', () {
    final smallBytes = File('$_fixtures/small.pmtiles').readAsBytesSync();
    final largeBytes = File('$_fixtures/large.pmtiles').readAsBytesSync();

    String pathOf(RegionEntity region) =>
        region.vectorPackage.target!.localFilePath!;

    test('a region archive cut off at 60 percent is skipped', () async {
      final cut = small();
      await start(regions: [cut, large()], world: true);
      File(pathOf(cut)).writeAsBytesSync(
        smallBytes.sublist(0, (smallBytes.length * 0.6).toInt()),
      );

      final tile = await get('vector/6/32/23.pbf');

      expect(tile.status, HttpStatus.ok);
      expect(tile.body, contains('large'));
    });

    test('a region archive cut off inside its header is skipped', () async {
      final cut = small();
      await start(regions: [cut, large()], world: true);
      File(pathOf(cut)).writeAsBytesSync(smallBytes.sublist(0, 100));

      expect((await get('vector/6/32/23.pbf')).body, contains('large'));
    });

    test(
      'a region archive with extra bytes at the end is still served',
      () async {
        final padded = small();
        await start(regions: [padded, large()], world: true);
        File(pathOf(padded))
            .writeAsBytesSync([...smallBytes, ...Uint8List(4096)]);

        expect((await get('vector/6/32/23.pbf')).body, contains('small'));
      },
    );

    test('a file that is no archive and an empty file are skipped', () async {
      final text = region('text', 'small', minLon: 0, maxLon: 5.625);
      final empty = region('empty', 'small', minLon: 0, maxLon: 5.625);
      await start(regions: [text, empty, large()], world: true);
      File(pathOf(text)).writeAsStringSync('this is not a map archive');
      File(pathOf(empty)).writeAsBytesSync(const []);

      final tile = await get('vector/6/32/23.pbf');

      expect(tile.status, HttpStatus.ok);
      expect(tile.body, contains('large'));
    });

    test('an archive cut off after it was opened is skipped', () async {
      final cut = small();
      await start(regions: [cut, large()], world: true);
      expect((await get('vector/6/32/23.pbf')).body, contains('small'));

      File(pathOf(cut)).writeAsBytesSync(
        smallBytes.sublist(0, (smallBytes.length * 0.6).toInt()),
      );

      expect((await get('vector/6/32/23.pbf')).body, contains('large'));
    });

    test('a region file replaced by another archive is served anew', () async {
      final replaced = small();
      await start(regions: [replaced], world: true);
      expect((await get('vector/6/33/23.pbf')).body, contains('world'));

      File(pathOf(replaced)).writeAsBytesSync(largeBytes);

      expect((await get('vector/6/33/23.pbf')).body, contains('large'));
    });

    test('a rejected file that is replaced by an intact one is used', () async {
      final fixed = small();
      await start(regions: [fixed], world: true);
      File(pathOf(fixed)).writeAsBytesSync(
        smallBytes.sublist(0, (smallBytes.length * 0.6).toInt()),
      );
      expect((await get('vector/6/32/23.pbf')).body, contains('world'));
      expect((await get('vector/6/32/23.pbf')).body, contains('world'));

      File(pathOf(fixed)).writeAsBytesSync(smallBytes);

      expect((await get('vector/6/32/23.pbf')).body, contains('small'));
    });

    test(
      'more archives than the handle cache holds all answer in parallel',
      () async {
        // Twelve regions that all overlap the requested tiles. Region i is the
        // only one holding tile 6/(32+i)/23, so that request has to get past i
        // archives first. The tiles sit behind a leaf directory, so reading one
        // takes two reads from the file, and a cache that drops and closes an
        // archive in between breaks the answer.
        final regions = [
          for (var i = 0; i < 12; i++)
            region(
              'r${i.toString().padLeft(2, '0')}',
              'small',
              minLon: -100.0 - i,
              maxLon: 100.0 + i,
              minLat: -50.0 - i,
              maxLat: 50.0 + i,
            ),
        ];
        for (var i = 0; i < regions.length; i++) {
          File(pathOf(regions[i])).writeAsBytesSync(
            _archive({
              0: 'decoy'.codeUnits,
              ZXY(6, 32 + i, 23).toTileId(): 'hit-$i'.codeUnits,
            }, leaf: true),
          );
        }
        await start(regions: regions, world: true);

        // Started one after the other without waiting for the answers, so the
        // requests are at different archives at any moment instead of moving in
        // lock step.
        final random = Random(1);
        final wanted = [for (var n = 0; n < 300; n++) random.nextInt(12)];
        final pending =
            <Future<({int status, String body, String? location})>>[];
        for (final i in wanted) {
          pending.add(get('vector/6/${32 + i}/23.pbf'));
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        final answers = await Future.wait(pending);

        for (var n = 0; n < answers.length; n++) {
          expect(answers[n].status, HttpStatus.ok, reason: 'request $n');
          expect(answers[n].body, 'hit-${wanted[n]}', reason: 'request $n');
        }
      },
    );

    test('an archive missing its last byte is skipped as a whole', () async {
      final cut = small();
      await start(regions: [cut, large()], world: true);
      File(pathOf(cut))
          .writeAsBytesSync(smallBytes.sublist(0, smallBytes.length - 1));

      // The tile itself is complete in the file, but the file is not.
      expect((await get('vector/6/32/23.pbf')).body, contains('large'));
    });

    test(
      'a complete tile with no content is answered with an empty 200',
      () async {
        final emptyArchive = region('empty', 'small', minLon: -10, maxLon: 20);
        File(pathOf(emptyArchive)).writeAsBytesSync(_archive({0: const []}));
        await start(regions: [emptyArchive], world: true);

        final tile = await get('vector/0/0/0.pbf');

        expect(tile.status, HttpStatus.ok);
        expect(tile.body, isEmpty);
      },
    );
  });

  group('upstream template', () {
    test('a template that becomes known after a 503 is used at once', () async {
      await start(vectorTemplate: null);
      expect(
        (await get('vector/6/34/23.pbf')).status,
        HttpStatus.serviceUnavailable,
      );

      knownVectorTemplate = _vectorTemplate;

      final tile = await get('vector/6/34/23.pbf');
      expect(tile.status, HttpStatus.found);
      expect(tile.location, 'https://tiles.example/6/34/23.pbf');
    });
  });
}

/// Puts together a PMTiles archive holding [tiles] (tile id to content, each
/// stored gzip compressed), for what tippecanoe does not write: a tile that is
/// stored in full and decodes to nothing, and tiles behind a leaf directory.
///
/// Layout: header, root directory, empty metadata, leaf directories, tile
/// data. With [leaf] the root holds one pointer to a leaf directory that
/// holds the tile entries.
Uint8List _archive(Map<int, List<int>> tiles, {bool leaf = false}) {
  final ids = tiles.keys.toList()..sort();
  final stored = [for (final id in ids) gzip.encode(tiles[id]!)];

  List<int> varint(int value) {
    final bytes = <int>[];
    for (; value >= 0x80; value >>= 7) {
      bytes.add((value & 0x7f) | 0x80);
    }
    return bytes..add(value);
  }

  // Offsets are written as offset + 1, since 0 means "right after the
  // previous entry" and is not allowed for the first one.
  List<int> directory(
    List<({int id, int run, int length, int offset})> entries,
  ) {
    var previous = 0;
    final deltas = <int>[];
    for (final entry in entries) {
      deltas.add(entry.id - previous);
      previous = entry.id;
    }
    return [
      ...varint(entries.length),
      for (final delta in deltas) ...varint(delta),
      for (final entry in entries) ...varint(entry.run),
      for (final entry in entries) ...varint(entry.length),
      for (final entry in entries) ...varint(entry.offset + 1),
    ];
  }

  var offset = 0;
  final tileEntries = <({int id, int run, int length, int offset})>[];
  for (var i = 0; i < ids.length; i++) {
    tileEntries.add((
      id: ids[i],
      run: 1,
      length: stored[i].length,
      offset: offset,
    ));
    offset += stored[i].length;
  }
  final leafBytes = leaf ? directory(tileEntries) : <int>[];
  final root = leaf
      ? directory([
          (id: ids.first, run: 0, length: leafBytes.length, offset: 0),
        ])
      : directory(tileEntries);
  final tileData = [for (final bytes in stored) ...bytes];

  const headerLength = 127;
  final afterRoot = headerLength + root.length;
  final header = ByteData(headerLength);
  void u64(int at, int value) => header.setUint64(at, value, Endian.little);
  Uint8List.view(header.buffer).setAll(0, 'PMTiles'.codeUnits);
  header.setUint8(7, 3);
  u64(8, headerLength);
  u64(16, root.length);
  u64(24, afterRoot);
  u64(32, 0);
  u64(40, afterRoot);
  u64(48, leafBytes.length);
  u64(56, afterRoot + leafBytes.length);
  u64(64, tileData.length);
  u64(72, ids.length);
  u64(80, ids.length);
  u64(88, ids.length);
  header.setUint8(96, 1); // clustered
  header.setUint8(97, 1); // directories not compressed
  header.setUint8(98, 2); // tiles gzip compressed
  header.setUint8(99, 1); // vector tiles
  return Uint8List.fromList([
    ...Uint8List.view(header.buffer),
    ...root,
    ...leafBytes,
    ...tileData,
  ]);
}
