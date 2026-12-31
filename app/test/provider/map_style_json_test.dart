import 'dart:convert';

import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/map_style_sources.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/map_style_json_provider.dart';
import 'package:wanderer/provider/map_style_sources_provider.dart';
import 'package:wanderer/provider/region/tile_proxy_provider.dart';
import 'package:wanderer/util/map/contour_tile.dart';
import 'package:wanderer/util/region/map_cache_path.dart';
import 'package:wanderer/util/region/proxy_style_rewriter.dart';

import '../support/elevation_fixture.dart';
import '../support/map_expression.dart';
import '../support/vector_tile.dart';

/// Collects the URL-bearing string fields of a composed style — every source's
/// `tiles` entries + `url`, plus top-level `glyphs`/`sprite`. Deliberately
/// excludes `attribution` HTML, which legitimately carries `https://` links
/// (mirrors proxy_style_rewriter_test.dart's scheme-allowlist precedent).
List<String> _urlFields(Map<String, dynamic> style) {
  final urls = <String>[];
  final glyphs = style['glyphs'];
  final sprite = style['sprite'];
  if (glyphs is String) urls.add(glyphs);
  if (sprite is String) urls.add(sprite);
  if (sprite is List) {
    urls.addAll([for (final s in sprite) (s as Map)['url'] as String]);
  }

  final sources = style['sources'];
  if (sources is Map) {
    for (final source in sources.values) {
      if (source is! Map) continue;
      final url = source['url'];
      if (url is String) urls.add(url);
      final tiles = source['tiles'];
      if (tiles is List) {
        for (final t in tiles) {
          if (t is String) urls.add(t);
        }
      }
    }
  }
  return urls;
}

/// Every icon name in [expression], as far as it is spelled out.
Iterable<String> _iconNames(Object? expression) sync* {
  if (expression is String) yield expression;
  if (expression is List) {
    for (final part in expression) {
      yield* _iconNames(part);
    }
  }
}

const _sources = MapStyleSources(
  tileUrl: 'https://tiles.example.org/{z}/{x}/{y}.mvt',
  glyphUrl: 'https://tiles.example.org/glyphs/{fontstack}/{range}.pbf',
  spriteUrl: 'https://tiles.example.org/sprites',
);

/// The shipped style as the provider hands it to a map.
Future<Map<String, dynamic>> _filled(
  String asset, {
  String unit = 'metric',
}) async {
  final filled = fillMapStyle(
    await rootBundle.loadString(asset),
    sources: _sources,
    dark: asset.contains('dark'),
    proxyBaseUrl: 'http://127.0.0.1:54321/secret',
    unit: unit,
  );
  return jsonDecode(filled) as Map<String, dynamic>;
}

/// The first contour zoom whose tiles have lines of each rank.
Map<int, int> _firstZooms({required bool imperial}) {
  final first = <int, int>{};
  for (var z = contourMinZoom; z <= contourMaxZoom; z++) {
    final tile = contourTile(
      contourWindow((gx, gy) => 100 + 2.0 * gx, z, 0, 0),
      zoom: z,
      imperial: imperial,
    );
    for (final line in contourLines(tile)) {
      first.putIfAbsent(line.rank, () => z);
    }
  }
  return first;
}

List<Map<String, dynamic>> _layers(Map<String, dynamic> style) =>
    (style['layers'] as List).cast<Map<String, dynamic>>();

Map<String, dynamic> _layer(Map<String, dynamic> style, String id) =>
    _layers(style).singleWhere((layer) => layer['id'] == id);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const proxyBaseUrl = 'http://127.0.0.1:54321';
  const assets = <String>[
    'assets/map/wanderer_light.json',
    'assets/map/wanderer_dark.json',
  ];

  test('every icon of the dark style comes from its named sprite', () async {
    final style = jsonDecode(
      await rootBundle.loadString('assets/map/wanderer_dark.json'),
    );
    expect(style['sprite'], [
      {'id': 'dark', 'url': '__SPRITE_URL__'},
    ]);
    for (final layer in style['layers'] as List) {
      final icon = (layer['layout'] as Map?)?['icon-image'];
      if (icon == null) continue;
      expect(
        _iconNames(icon).where((name) => name.startsWith('dark:')),
        isNotEmpty,
        reason: layer['id'] as String,
      );
    }
  });

  group('shipped style assets composed through rewriteStyleForProxy', () {
    for (final asset in assets) {
      test('$asset — emits only loopback URL fields', () async {
        final result = rewriteStyleForProxy(
          await _filled(asset),
          proxyBaseUrl: proxyBaseUrl,
        );

        // Vector tiles resolve through the loopback proxy.
        final protomaps = (result['sources'] as Map)['protomaps'] as Map;
        expect(protomaps['tiles'], <String>[
          '$proxyBaseUrl/vector/{z}/{x}/{y}.pbf',
        ]);

        // Glyphs + sprite resolve through the loopback proxy too.
        expect(result['glyphs'], startsWith('http://127.0.0.1:'));

        expect(_urlFields(result), everyElement(startsWith('http://127')));

        // No shipped-asset sentinel token or live https:// endpoint survives
        // in any URL field — rewriteStyleForProxy overwrites every one.
        for (final url in _urlFields(result)) {
          expect(
            url.contains('__TILE_URL__') ||
                url.contains('__GLYPH_URL__') ||
                url.contains('__SPRITE_URL__'),
            isFalse,
            reason: 'unsubstituted sentinel leaked into $url',
          );
          expect(
            url.contains('https://'),
            isFalse,
            reason: 'live endpoint leaked into $url',
          );
        }
      });
    }
  });

  for (final asset in assets) {
    group('contours in $asset', () {
      late Map<String, dynamic> style;
      setUpAll(() async => style = await _filled(asset));

      Object? paint(String layer, String property, int rank, double zoom) =>
          evaluate(
            (_layer(style, layer)['paint'] as Map)[property] ??
                (_layer(style, layer)['layout'] as Map)[property],
            zoom: zoom,
            properties: {'rank': rank, 'ele': 100},
          );
      num line(int rank, double zoom) =>
          paint('contours', 'line-opacity', rank, zoom)! as num;
      num width(int rank, double zoom) =>
          paint('contours', 'line-width', rank, zoom)! as num;
      num label(int rank, double zoom) =>
          paint('contour_labels', 'text-opacity', rank, zoom)! as num;

      // The zoom each set of labels appears at.
      const labelled = {0: 12, 1: 13, 3: 14};

      for (final imperial in [false, true]) {
        test(
          'lines are invisible where they first exist, imperial: $imperial',
          () {
            final first = _firstZooms(imperial: imperial);

            expect(first.keys, unorderedEquals([0, 1, 2, 3, 4]));
            for (final MapEntry(key: rank, value: zoom) in first.entries) {
              expect(line(rank, zoom.toDouble()), 0, reason: 'rank $rank');
              final full = line(rank, 22);
              expect(full, greaterThan(0), reason: 'rank $rank');
              expect(line(rank, zoom + 1), full, reason: 'rank $rank');
            }
          },
        );
      }

      test('labels are invisible where they appear', () {
        for (final MapEntry(key: rank, value: zoom) in labelled.entries) {
          expect(label(rank, zoom.toDouble()), 0, reason: 'rank $rank');
          expect(label(rank, zoom + 1), 1, reason: 'rank $rank');
        }
      });

      test('nothing fades out again on zooming in', () {
        for (var rank = 0; rank <= 4; rank++) {
          for (var zoom = 12.0; zoom < 22; zoom += 0.25) {
            final reason = 'rank $rank at $zoom';
            final next = zoom + 0.25;
            expect(
              line(rank, next),
              greaterThanOrEqualTo(line(rank, zoom)),
              reason: reason,
            );
            expect(
              width(rank, next),
              greaterThanOrEqualTo(width(rank, zoom)),
              reason: reason,
            );
            if (labelled.containsKey(rank)) {
              expect(
                label(rank, next),
                greaterThanOrEqualTo(label(rank, zoom)),
                reason: reason,
              );
            }
          }
        }
      });

      test('every fifth line is thick', () {
        expect(
          [for (var r = 0; r <= 4; r++) width(r, 13)],
          [1.1, 0.6, 0.6, 1.1, 0.6],
        );
        expect(
          [for (var r = 0; r <= 4; r++) width(r, 14)],
          [1.1, 1.1, 0.6, 1.1, 0.6],
        );
      });

      test('zoom stops are whole numbers, the zoom read only there', () {
        bool readsZoom(Object? value) =>
            value is List && ('$value' == '[zoom]' || value.any(readsZoom));

        for (final id in ['contours', 'contour_labels']) {
          final layer = _layer(style, id);
          expect(readsZoom(layer['filter']), isFalse, reason: id);
          for (final group in ['paint', 'layout']) {
            for (final MapEntry(:key, :value)
                in ((layer[group] ?? {}) as Map).entries) {
              final reason = '$id $key';
              if (value is! List || value.first != 'interpolate') {
                expect(readsZoom(value), isFalse, reason: reason);
                continue;
              }
              expect(value[2], ['zoom'], reason: reason);
              for (var i = 3; i < value.length; i += 2) {
                expect(value[i], isA<int>(), reason: reason);
                expect(readsZoom(value[i + 1]), isFalse, reason: reason);
              }
            }
          }
        }
      });

      test('labels carry the height of every fifth line', () {
        final layer = _layer(style, 'contour_labels');
        for (var rank = 0; rank <= 4; rank++) {
          expect(
            evaluate(layer['filter'], zoom: 14, properties: {'rank': rank}),
            labelled.containsKey(rank),
            reason: 'rank $rank',
          );
        }
        expect(
          evaluate(
            (layer['layout'] as Map)['text-field'],
            zoom: 14,
            properties: {'ele': 1200},
          ),
          '1200',
        );
      });

      test('lines lie on the shading, under roads and every other label', () {
        final ids = [for (final layer in _layers(style)) layer['id']];
        final at = ids.indexOf('contours');

        expect(at, ids.indexOf('hillshade') + 1);
        // Runways and taxiways are airfield ground, under the shading.
        final roads = [
          for (final layer in _layers(style))
            if (layer['source-layer'] == 'roads' &&
                layer['id'] != 'roads_runway' &&
                layer['id'] != 'roads_taxiway')
              ids.indexOf(layer['id']),
        ];
        expect(roads, isNotEmpty);
        expect(roads, everyElement(greaterThan(at)));
        expect(
          _layers(style).firstWhere((l) => l['type'] == 'symbol')['id'],
          'contour_labels',
        );
        for (final font
            in (_layer(style, 'contour_labels')['layout'] as Map)['text-font']
                as List) {
          expect(allowedFontstacks, contains(font));
        }
      });

      test('tiles of zoom 12 to 14, layers from zoom 12', () {
        final source = (style['sources'] as Map)['contourSource'] as Map;
        expect(source['type'], 'vector');
        expect(source['minzoom'], contourMinZoom);
        expect(source['maxzoom'], contourMaxZoom);
        for (final id in ['contours', 'contour_labels']) {
          final layer = _layer(style, id);
          expect(layer['minzoom'], 12);
          expect(layer['source'], 'contourSource');
          expect(layer['source-layer'], 'contour');
        }
      });
    });
  }

  group('mapStyleJsonProvider', () {
    const proxy = 'http://127.0.0.1:54321/secret';
    var mode = ThemeMode.light;
    var unit = 'metric';
    late ProviderContainer container;

    setUp(() {
      mode = ThemeMode.light;
      unit = 'metric';
      container = ProviderContainer(
        overrides: [
          themeModeProvider.overrideWith((ref) => mode),
          unitProvider.overrideWith((ref) => unit),
          mapStyleSourcesProvider.overrideWithBuild((ref, _) => _sources),
          tileProxyBaseUrlProvider.overrideWithValue(proxy),
        ],
      );
      addTearDown(container.dispose);
    });

    Future<String> read() => container.read(mapStyleJsonProvider.future);
    Map<String, dynamic> source(String style, String name) =>
        ((jsonDecode(style) as Map)['sources'] as Map)[name]
            as Map<String, dynamic>;

    test('elevation and contours come from the proxy', () async {
      final style = await read();

      expect(source(style, 'contourSource')['tiles'], [
        '$proxy/contour/$contourVersion/metric/{z}/{x}/{y}.pbf',
      ]);
      final elevation = source(style, 'hillshadeSource');
      expect(elevation['tiles'], ['$proxy/dem/{z}/{x}/{y}.png']);
      expect(elevation['encoding'], 'terrarium');
      expect(elevation['tileSize'], 512);
      expect(elevation['minzoom'], 7);
      expect(elevation['maxzoom'], 12);
      expect(elevation.containsKey('url'), isFalse);
      expect(
        elevation['attribution'],
        contains('https://mapterhorn.com/attribution'),
      );
      expect(style, isNot(matches(RegExp('__[A-Z_]+__'))));
    });

    test('follows the unit, also across a theme change', () async {
      final metric = await read();

      unit = 'imperial';
      container.invalidate(unitProvider);
      final imperial = await read();
      expect(imperial, isNot(metric));
      expect(source(imperial, 'contourSource')['tiles'], [
        '$proxy/contour/$contourVersion/imperial/{z}/{x}/{y}.pbf',
      ]);

      mode = ThemeMode.dark;
      container.invalidate(themeModeProvider);
      final dark = await read();
      expect(dark, isNot(imperial));
      expect(
        source(dark, 'contourSource')['tiles'],
        source(imperial, 'contourSource')['tiles'],
      );
    });
  });
}
