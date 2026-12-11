import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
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

  Future<TileProxyServer> start({
    List<RegionEntity> regions = const [],
    bool world = false,
    String? vectorTemplate = _vectorTemplate,
  }) async {
    final worldPath = p.join(dir.path, 'world.pmtiles');
    if (world) copyOf('world', 'world.pmtiles');
    return proxy = await TileProxyServer.startWith(
      secret: 'secret',
      cacheRoot: p.join(dir.path, 'map_cache'),
      worldArchivePath: worldPath,
      regions: () => regions,
      styleSources: () => vectorTemplate == null
          ? null
          : MapStyleSources(
              tileUrl: vectorTemplate,
              glyphUrl: 'https://glyphs.example/{fontstack}/{range}.pbf',
              spriteUrl: 'https://sprites.example/sprite',
            ),
      demTemplate: () => _demTemplate,
    );
  }

  Future<({int status, String body, String? location})> get(
    String path,
  ) async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(
        Uri.parse('${proxy!.baseUrl}/$path'),
      );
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

    test('a tile missing from the first region comes from the next one', () async {
      await start(regions: [small(), large()], world: true);

      // Region small ends at the edge of this tile, so both overlap it.
      final tile = await get('vector/6/33/23.pbf');

      expect(tile.status, HttpStatus.ok);
      expect(tile.body, contains('large'));
    });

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

    test('without a world archive and without a template the miss is 503', () async {
      await start(regions: [small(), large()], vectorTemplate: null);

      expect(
        (await get('vector/6/34/23.pbf')).status,
        HttpStatus.serviceUnavailable,
      );
    });

    test('with no region only the world archive up to zoom 6 answers', () async {
      await start(world: true);

      final low = await get('vector/6/34/23.pbf');
      final high = await get('vector/7/69/46.pbf');

      expect(low.body, contains('world'));
      expect(high.status, HttpStatus.found);
      expect(high.location, 'https://tiles.example/7/69/46.pbf');
    });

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

    test('a region file gone from disk hands over to the next candidate', () async {
      final first = small();
      await start(regions: [first, large()], world: true);
      expect((await get('vector/6/32/23.pbf')).body, contains('small'));

      File(first.vectorPackage.target!.localFilePath!).deleteSync();

      expect((await get('vector/6/32/23.pbf')).body, contains('large'));
    });
  });
}
