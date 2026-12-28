import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:wanderer/models/map_style_sources.dart';
import 'package:wanderer/services/tile_proxy_server.dart';

import 'glyph_test_server.dart';

/// Sends requests for [host] to [glyphs], so the proxy, which refuses
/// loopback addresses upstream, reaches the local test server.
class _RouteHostTo extends HttpOverrides {
  _RouteHostTo(this.host, this.glyphs);

  final String host;
  final GlyphTestServer glyphs;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final port = Uri.parse(glyphs.base()).port;
    return super.createHttpClient(context)
      ..findProxy = (uri) =>
          uri.host == host ? 'PROXY 127.0.0.1:$port' : 'DIRECT';
  }
}

void main() {
  const host = 'glyphs.example';
  const fontstack = 'Noto Sans Regular';

  late Directory dir;
  late GlyphTestServer glyphs;
  late TileProxyServer proxy;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('tile_proxy_asset_');
    glyphs = await GlyphTestServer.start();
    HttpOverrides.global = _RouteHostTo(host, glyphs);
    proxy = await TileProxyServer.startWith(
      secret: 'secret',
      cacheRoot: p.join(dir.path, 'map_cache'),
      worldArchivePath: p.join(dir.path, 'world.pmtiles'),
      regions: () => [],
      styleSources: () => const MapStyleSources(
        tileUrl: 'http://$host/tiles/{z}/{x}/{y}.pbf',
        glyphUrl: 'http://$host/v1/glyphs/{fontstack}/{range}.pbf',
        spriteUrl: 'http://$host/v1/sprite',
      ),
      demTemplate: () => null,
    );
  });

  tearDown(() async {
    await proxy.stop();
    HttpOverrides.global = null;
    await glyphs.close();
    dir.deleteSync(recursive: true);
  });

  Future<int> get(String path) async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse('${proxy.baseUrl}/$path'));
      request.followRedirects = false;
      final response = await request.close();
      await response.drain<void>();
      return response.statusCode;
    } finally {
      client.close(force: true);
    }
  }

  File cached(String relative) =>
      File(p.join(dir.path, 'map_cache', relative));

  final glyphPath = 'glyphs/${Uri.encodeComponent(fontstack)}/0-255.pbf';
  final glyphFile = p.join('glyphs', fontstack, '0-255.pbf');

  test('a whole glyph file is served and stored', () async {
    expect(await get(glyphPath), HttpStatus.ok);
    expect(cached(glyphFile).existsSync(), isTrue);
    expect(glyphs.requests, [GlyphTestServer.glyphPath('/v1', fontstack, 0)]);
  });

  test('a page instead of a glyph file is neither served nor stored', () async {
    glyphs.faults[GlyphTestServer.glyphPath('/v1', fontstack, 0)] =
        GlyphFault.html;

    expect(await get(glyphPath), isNot(HttpStatus.ok));
    expect(cached(glyphFile).existsSync(), isFalse);
    expect(glyphs.requests, hasLength(1));
  });

  test('half a sprite image is neither served nor stored', () async {
    glyphs.faults[GlyphTestServer.spritePath('/v1', 'light@2x.png')] =
        GlyphFault.truncated;

    expect(await get('sprite/light@2x.png'), isNot(HttpStatus.ok));
    expect(glyphs.requests, hasLength(1));
    expect(cached(p.join('sprite', 'light@2x.png')).existsSync(), isFalse);
  });
}
