import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/components/base/trail_collection_map.dart';
import 'package:wanderer/models/map_style_sources.dart';
import 'package:wanderer/provider/map_style_json_provider.dart';
import 'package:wanderer/provider/map_style_sources_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';

import '../map/fake_map_platform.dart';

const _world = [-180, -85.0511, 180, 85.0511];

String _style(String name) => jsonEncode({
  'version': 8,
  'name': name,
  'sources': {
    'protomaps': {
      'type': 'vector',
      'tiles': ['http://127.0.0.1:1/vector/{z}/{x}/{y}.pbf'],
      'maxzoom': 14,
    },
    'hillshadeSource': {
      'type': 'raster-dem',
      'tiles': ['http://127.0.0.1:1/dem/{z}/{x}/{y}.png'],
    },
  },
  'layers': <Object>[],
});

final _light = _style('light');
final _dark = _style('dark');

class _Dark extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool value) => state = value;
}

final _darkProvider = NotifierProvider<_Dark, bool>(_Dark.new);

const _sources = MapStyleSources(
  tileUrl: 'https://tiles.example/{z}/{x}/{y}.pbf',
  glyphUrl: 'https://tiles.example/{fontstack}/{range}.pbf',
  spriteUrl: 'https://tiles.example/sprites',
);

/// The style sources provider, answering each build through [answer].
class _FakeSources extends MapStyleSourcesNotifier {
  _FakeSources(this.answer);

  final Future<MapStyleSources> Function(int call) answer;
  var _calls = 0;

  @override
  Future<MapStyleSources> build() => answer(++_calls);
}

/// A map in a pumped [TrailCollectionMap] with its style, connection status
/// and style sources under the test's control.
class _Map {
  _Map(this.tester, this.platform, this.container);

  final WidgetTester tester;
  final FakeMapPlatform platform;
  final ProviderContainer container;

  FakeMapState get state => platform.map;
  List<String> get styles => state.styles;

  Future<void> goOffline() async {
    container.read(onlineStatusProvider.notifier).markOffline();
    await tester.pump();
  }

  Future<void> goOnline() async {
    container.read(onlineStatusProvider.notifier).markOnline();
    await tester.pump();
  }

  Future<void> setDark(bool dark) async {
    container.read(_darkProvider.notifier).set(dark);
    await tester.pump();
  }

  /// Builds the widget again without any change of its inputs.
  Future<void> rebuild() async {
    (tester.element(find.byType(TrailCollectionMap))).markNeedsBuild();
    await tester.pump();
  }
}

Future<_Map> _open(
  WidgetTester tester, {
  bool reloadOnReconnect = true,
  Future<MapStyleSources> Function(int call)? sources,
}) async {
  final platform = FakeMapPlatform.install();
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      mapStyleJsonProvider.overrideWith(
        (ref) => ref.watch(_darkProvider) ? _dark : _light,
      ),
      mapStyleSourcesProvider.overrideWith(
        () => _FakeSources(sources ?? (_) async => _sources),
      ),
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: TrailCollectionMap(reloadOnReconnect: reloadOnReconnect),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return _Map(tester, platform, container);
}

Map<String, dynamic> _decode(String style) =>
    jsonDecode(style) as Map<String, dynamic>;

/// [style] without the bounds of its sources.
Map<String, dynamic> _withoutBounds(String style) {
  final decoded = _decode(style);
  for (final source in (decoded['sources'] as Map).values) {
    (source as Map).remove('bounds');
  }
  return decoded;
}

void main() {
  group('reloadOnReconnect', () {
    testWidgets('a return of the connection reloads the tiles once', (
      tester,
    ) async {
      final map = await _open(tester);
      expect(map.styles, isEmpty);

      await map.goOffline();
      expect(
        map.styles,
        isEmpty,
        reason: 'losing the connection changes nothing',
      );

      await map.goOnline();
      expect(map.styles, hasLength(1));
      expect(_withoutBounds(map.styles.single), _decode(_light));
      final sources = _decode(map.styles.single)['sources'] as Map;
      expect((sources['protomaps'] as Map)['bounds'], _world);
      expect((sources['hillshadeSource'] as Map)['bounds'], _world);

      await map.goOnline();
      expect(map.styles, hasLength(1), reason: 'no return, no reload');
    });

    testWidgets('the next return goes back to the style without bounds', (
      tester,
    ) async {
      final map = await _open(tester);

      await map.goOffline();
      await map.goOnline();
      await map.goOffline();
      await map.goOnline();

      expect(map.styles, hasLength(2));
      expect(map.styles.last, _light);
      expect(map.styles.last, isNot(map.styles.first));
    });

    testWidgets('a light/dark change keeps the variant, the next return '
        'still reloads', (tester) async {
      final map = await _open(tester);
      await map.goOffline();
      await map.goOnline();

      await map.setDark(true);
      expect(map.styles, hasLength(2));
      expect(_withoutBounds(map.styles.last), _decode(_dark));
      expect(map.styles.last, isNot(_dark), reason: 'bounds variant stays');

      await map.goOffline();
      await map.goOnline();
      expect(map.styles, hasLength(3));
      expect(map.styles.last, _dark);

      await map.setDark(false);
      expect(map.styles.last, _light, reason: 'variant without bounds stays');
    });

    testWidgets('rebuilds of the widget do not change the variant', (
      tester,
    ) async {
      final map = await _open(tester);
      await map.goOffline();
      await map.goOnline();
      await map.rebuild();
      await map.rebuild();

      await map.goOffline();
      await map.goOnline();

      expect(map.styles, hasLength(2));
      expect(map.styles.last, _light);
    });

    testWidgets('a reload does not touch the camera or the map', (
      tester,
    ) async {
      final map = await _open(tester);
      final state = map.state;

      await map.goOffline();
      await map.goOnline();

      expect(map.platform.created, [state]);
      expect(state.cameraCalls, isEmpty);
    });

    testWidgets('without the flag nothing is reloaded', (tester) async {
      final map = await _open(tester, reloadOnReconnect: false);

      await map.goOffline();
      await map.goOnline();

      expect(map.styles, isEmpty);
    });

    group('style sources missing after a start without connection', () {
      Future<_Map> openWithFailedSources(
        WidgetTester tester,
        Future<MapStyleSources> Function(int call) retry,
      ) async {
        final map = await _open(
          tester,
          sources: (call) =>
              call == 1 ? Future.error(StateError('offline')) : retry(call),
        );
        await map.goOffline();
        // The failed first fetch.
        map.container.read(mapStyleSourcesProvider);
        await tester.pump();
        return map;
      }

      testWidgets('are fetched before the style is reloaded', (tester) async {
        final answer = Completer<MapStyleSources>();
        final map = await openWithFailedSources(tester, (_) => answer.future);

        await map.goOnline();
        expect(map.styles, isEmpty, reason: 'still waiting for the sources');

        answer.complete(_sources);
        await tester.pump();
        expect(map.styles, hasLength(1));
      });

      testWidgets('the reload still happens when they fail again', (
        tester,
      ) async {
        final answer = Completer<MapStyleSources>();
        final map = await openWithFailedSources(tester, (_) => answer.future);

        await map.goOnline();
        answer.completeError(StateError('still offline'));
        await tester.pump();

        expect(map.styles, hasLength(1));
      });

      testWidgets('the wait ends after 10 seconds', (tester) async {
        final map = await openWithFailedSources(
          tester,
          (_) => Completer<MapStyleSources>().future,
        );

        await map.goOnline();
        await tester.pump(const Duration(seconds: 9));
        expect(map.styles, isEmpty);

        await tester.pump(const Duration(seconds: 2));
        expect(map.styles, hasLength(1));
      });
    });
  });

  testWidgets('a light/dark change swaps the style in place', (tester) async {
    final map = await _open(tester, reloadOnReconnect: false);

    await map.setDark(true);

    expect(map.styles, [_dark]);
    expect(map.platform.created, hasLength(1));
  });
}
