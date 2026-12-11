import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:skeletonizer/skeletonizer.dart';
import 'package:wanderer/components/base/trail_collection_map.dart';
import 'package:wanderer/components/base/wanderer_offline_state.dart';
import 'package:wanderer/components/map/cluster_layer.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/map_style_sources.dart';
import 'package:wanderer/models/category.dart';
import 'package:wanderer/models/subcategory.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/foreground_position_stream_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/map_style_json_provider.dart';
import 'package:wanderer/provider/map_style_sources_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/settings_provider.dart';
import 'package:wanderer/provider/trail/category_provider.dart';
import 'package:wanderer/provider/trail/map_cluster_search_provider.dart';
import 'package:wanderer/provider/trail/map_trail_search_provider.dart';
import 'package:wanderer/provider/trail/subcategory_provider.dart';
import 'package:wanderer/provider/trail/trail_filter_provider.dart';
import 'package:wanderer/routes/map_screen.dart';

import '../components/map/fake_map_platform.dart';

const _clusters = '/api/v1/search/trails/cluster';
const _trails = '/api/v1/search/trails';
const _health = '/api/v1/health';

/// The server behind the map tab: answers every endpoint it touches and keeps
/// a log of the requests.
class _Backend implements HttpClientAdapter {
  final requests = <String>[];

  /// When set, the answer to the trail list search waits for it.
  Completer<void>? holdTrailSearch;

  int count(String path) => requests.where((p) => p == path).length;

  int get searches => count(_clusters) + count(_trails);

  ResponseBody _json(Object body) => ResponseBody.fromString(
    jsonEncode(body),
    200,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    requests.add(path);
    if (path.endsWith('/trail/filter')) {
      return _json({
        'min_distance': 0.0,
        'max_distance': 42000.0,
        'min_elevation_gain': 0.0,
        'max_elevation_gain': 3000.0,
        'min_elevation_loss': 0.0,
        'max_elevation_loss': 2500.0,
        'min_duration': 0.0,
        'max_duration': 86400.0,
      });
    }
    if (path == _clusters) {
      return _json({'type': 'FeatureCollection', 'features': <Object>[]});
    }
    if (path == _trails) {
      await holdTrailSearch?.future;
      return _json({'hits': <Object>[]});
    }
    return _json({});
  }

  @override
  void close({bool force = false}) {}
}

class _StubApi extends Api {
  _StubApi(this.backend);

  final _Backend backend;

  @override
  Dio build() {
    final dio = Dio(BaseOptions(baseUrl: 'https://server.example/api/v1'));
    dio.httpClientAdapter = backend;
    return dio;
  }
}

class _StubAuth extends Auth {
  @override
  Future<UserEntity?> build() async => null;
}

class _NoCategories extends CategoryNotifier {
  @override
  Future<List<Category>> build() async => const [];
}

class _StubSources extends MapStyleSourcesNotifier {
  @override
  Future<MapStyleSources> build() async => const MapStyleSources(
    tileUrl: 'https://tiles.example/{z}/{x}/{y}.pbf',
    glyphUrl: 'https://tiles.example/{fontstack}/{range}.pbf',
    spriteUrl: 'https://tiles.example/sprites',
  );
}

final _style = jsonEncode({
  'version': 8,
  'sources': {
    'protomaps': {
      'type': 'vector',
      'tiles': ['http://127.0.0.1:1/vector/{z}/{x}/{y}.pbf'],
    },
  },
  'layers': <Object>[],
});

/// A pumped [MapScreen] on a fake native map.
class _MapTab {
  _MapTab(this.tester, this.container, this.backend, this.platform);

  final WidgetTester tester;
  final ProviderContainer container;
  final _Backend backend;
  final FakeMapPlatform platform;

  FakeMapState get map => platform.map;

  AppLocalizations get l10n =>
      AppLocalizations.of(tester.element(find.byType(MapScreen)))!;

  /// Whether the result list in the sheet shows its loading skeleton.
  bool get sheetIsSkeleton => tester
      .widget<SkeletonizerScope>(
        find.descendant(
          of: find.byType(DraggableScrollableSheet),
          matching: find.byType(SkeletonizerScope),
        ),
      )
      .enabled;

  /// Lets the debounce of a started search pass and the search finish.
  Future<void> settle() => tester.pump(const Duration(seconds: 1));

  Future<void> goOffline() async {
    container.read(onlineStatusProvider.notifier).markOffline();
    await tester.pump();
  }

  Future<void> goOnline() async {
    container.read(onlineStatusProvider.notifier).markOnline();
    await tester.pump();
  }
}

Future<_MapTab> _open(WidgetTester tester, {bool online = true}) async {
  tester.view.physicalSize = const Size(1080, 2000);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);

  final platform = FakeMapPlatform.install();
  final backend = _Backend();
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      apiProvider.overrideWith(() => _StubApi(backend)),
      authProvider.overrideWith(_StubAuth.new),
      mapStyleJsonProvider.overrideWith((ref) => _style),
      mapStyleSourcesProvider.overrideWith(_StubSources.new),
      settingsProvider.overrideWithValue(null),
      categoryProvider.overrideWith(_NoCategories.new),
      subcategoryProvider.overrideWithValue(const <Subcategory>[]),
      unitProvider.overrideWithValue('metric'),
      liveLocationProvider.overrideWith((ref) => const Stream.empty()),
    ],
  );
  addTearDown(container.dispose);
  if (!online) container.read(onlineStatusProvider.notifier).markOffline();

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(
          body: MapScreen(
            initialCenter: ml.Geographic(lat: 47, lon: 11),
            initialZoom: 9,
          ),
        ),
      ),
    ),
  );
  final tab = _MapTab(tester, container, backend, platform);
  await tab.settle();
  return tab;
}

void main() {
  testWidgets(
    'offline from the start the map is there and nothing is searched',
    (tester) async {
      final tab = await _open(tester, online: false);

      expect(find.byType(TrailCollectionMap), findsOneWidget);
      expect(tab.platform.created, hasLength(1));
      expect(find.byType(WandererOfflineState), findsNothing);
      expect(find.text(tab.l10n.offline_title), findsOneWidget);
      expect(tab.backend.searches, 0);
    },
  );

  testWidgets('losing the connection leaves the map alone', (tester) async {
    final tab = await _open(tester);
    final map = tab.map;
    expect(tab.backend.searches, 2);

    await tab.goOffline();
    await tab.settle();

    expect(find.text(tab.l10n.offline_title), findsOneWidget);
    expect(tab.platform.created, [map]);
    expect(map.cameraCalls, isEmpty);
    expect(map.styles, isEmpty);
    expect(tab.backend.searches, 2);
  });

  testWidgets(
    'the return of the connection reloads the map and searches once',
    (tester) async {
      final tab = await _open(tester);
      final map = tab.map;
      expect(map.fakeStyle.sourceIds, [kClusterSourceId]);
      await tab.goOffline();
      await tab.settle();

      await tab.goOnline();
      await tab.settle();

      expect(map.styles, hasLength(1));
      expect(map.fakeStyle.sourceIds, [kClusterSourceId]);
      expect(tab.platform.created, [map]);
      expect(map.cameraCalls, isEmpty);
      expect(tab.backend.count(_clusters), 2);
      expect(tab.backend.count(_trails), 2);
      expect(find.text(tab.l10n.offline_title), findsNothing);
    },
  );

  testWidgets('the sheet shows its loading skeleton while the searches run', (
    tester,
  ) async {
    final tab = await _open(tester);
    await tab.goOffline();
    await tab.settle();

    tab.backend.holdTrailSearch = Completer<void>();
    await tab.goOnline();
    await tab.settle();

    expect(find.byType(WandererOfflineState), findsNothing);
    expect(tab.sheetIsSkeleton, isTrue);

    tab.backend.holdTrailSearch!.complete();
    await tab.settle();
    expect(tab.sheetIsSkeleton, isFalse);
  });

  testWidgets('a filter change while offline searches nothing and fails '
      'nowhere', (tester) async {
    final tab = await _open(tester);
    await tab.goOffline();
    final before = tab.backend.searches;

    tab.container
        .read(trailFilterProvider('map').notifier)
        .updateFilter((f) => f.copyWith(liked: !(f.liked ?? false)));
    await tab.settle();

    expect(tab.backend.searches, before);
    final trails = tab.container.read(
      mapTrailSearchProvider(authorId: null, filterId: 'map'),
    );
    final clusters = tab.container.read(
      mapClusterSearchProvider(authorId: null, filterId: 'map'),
    );
    expect(trails.hasError, isFalse);
    expect(clusters.hasError, isFalse);
    expect(find.text(tab.l10n.offline_title), findsOneWidget);
  });

  testWidgets('offline, a map that stops moving checks the server once, and '
      'finding it brings the map back', (tester) async {
    final tab = await _open(tester);
    await tab.goOffline();
    await tab.settle();

    tab.map.emit(const ml.MapEventCameraIdle());
    await tab.settle();

    expect(tab.backend.count(_health), 1);
    expect(tab.map.styles, hasLength(1));
    expect(find.text(tab.l10n.offline_title), findsNothing);
  });

  testWidgets('online, a map that stops moving checks nothing', (tester) async {
    final tab = await _open(tester);

    tab.map.emit(const ml.MapEventCameraIdle());
    await tab.settle();

    expect(tab.backend.count(_health), 0);
  });
}
