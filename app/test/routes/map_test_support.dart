import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/models/category.dart';
import 'package:wanderer/models/map_style_sources.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/map_style_sources_provider.dart';
import 'package:wanderer/provider/trail/category_provider.dart';
import 'package:wanderer/provider/trail/trail_library_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:skeletonizer/skeletonizer.dart';
import 'package:wanderer/components/base/wanderer_offline_banner.dart';
import 'package:wanderer/components/map/cluster_layer.dart';
import 'package:wanderer/components/map/map_marker_gestures.dart';
import 'package:wanderer/components/trail/trail_card.dart';
import 'package:wanderer/components/trail/trail_list_item.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/subcategory.dart';
import 'package:wanderer/models/trail_summary.dart';
import 'package:wanderer/provider/foreground_position_stream_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/map_style_json_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/settings_provider.dart';
import 'package:wanderer/provider/trail/subcategory_provider.dart';
import 'package:wanderer/provider/trail/trail_polyline_provider.dart';
import 'package:wanderer/routes/map_screen.dart';
import 'package:wanderer/theme/offline_icon.dart';

import '../components/map/fake_map_platform.dart';

const clusterPath = '/api/v1/search/trails/cluster';
const trailPath = '/api/v1/search/trails';
const healthPath = '/api/v1/health';

/// The server behind a map screen: answers every endpoint it touches and keeps
/// a log of the requests.
class MapBackend implements HttpClientAdapter {
  final requests = <String>[];

  /// When set, the answer to the trail list search waits for it.
  Completer<void>? holdTrailSearch;

  /// When set, the answer to the cluster search waits for it.
  Completer<void>? holdClusterSearch;

  /// When set, the answer to the filter bounds request waits for it.
  Completer<void>? holdFilter;

  /// When true, the filter bounds request fails with a server error.
  bool failFilter = false;

  /// The status of the health answer; 503 keeps an offline app offline when
  /// the map stops moving and the server is looked for.
  int healthStatus = 200;

  /// The trail hits the trail list search answers with; see [trailHit].
  List<Map<String, dynamic>> trailHits = [];

  /// The features the cluster search answers with; see [clusterPoint].
  List<Map<String, dynamic>> clusterFeatures = [];

  int count(String path) => requests.where((p) => p == path).length;

  int get searches => count(clusterPath) + count(trailPath);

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
      await holdFilter?.future;
      if (failFilter) {
        return ResponseBody.fromString(
          '{}',
          500,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      }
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
    if (path == clusterPath) {
      await holdClusterSearch?.future;
      return _json({'type': 'FeatureCollection', 'features': clusterFeatures});
    }
    if (path == trailPath) {
      await holdTrailSearch?.future;
      return _json({'hits': trailHits});
    }
    if (path == healthPath) {
      return ResponseBody.fromString(
        '{}',
        healthStatus,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    return _json({});
  }

  @override
  void close({bool force = false}) {}
}

/// A trail as the server's trail search returns it.
Map<String, dynamic> trailHit(
  String id, {
  String? name,
  double lat = 47.0,
  double lon = 11.0,
}) => {
  'id': id,
  'author': 'actor_1',
  'author_name': 'tester',
  'author_avatar': '',
  'name': name ?? 'Server $id',
  'description': '',
  'location': '',
  'distance': 1000.0,
  'elevation_gain': 100.0,
  'elevation_loss': 100.0,
  'duration': 3600.0,
  'difficulty': 0,
  'completed': false,
  'date': 0,
  'created': 0,
  'public': true,
  'thumbnail': '',
  'like_count': 0,
  'gpx': '',
  '_geo': {'lat': lat, 'lng': lon},
};

/// A single trail as the server's cluster search returns it.
Map<String, dynamic> clusterPoint(
  String id, {
  double lat = 47.0,
  double lon = 11.0,
}) => {
  'type': 'Feature',
  'geometry': {
    'type': 'Point',
    'coordinates': [lon, lat],
  },
  'properties': {'id': id, 'point_count': 1},
};

class MapStubApi extends Api {
  MapStubApi(this.backend);

  final MapBackend backend;

  @override
  Dio build() {
    final dio = Dio(BaseOptions(baseUrl: 'https://server.example/api/v1'));
    dio.httpClientAdapter = backend;
    return dio;
  }
}

class MapStubAuth extends Auth {
  @override
  Future<UserEntity?> build() async => null;
}

class MapStubSignedInAuth extends Auth {
  @override
  Future<UserEntity?> build() async => UserEntity(
    id: 'user-test-id',
    collectionId: 'users',
    collectionName: 'users',
    actorId: 'actor-id',
    username: 'tester',
    preferredUsername: 'tester',
    email: 'tester@example.com',
    iri: 'https://example.com/u/tester',
    serverUrl: 'https://example.com',
    created: DateTime(2024),
    updated: DateTime(2024),
    avatar: null,
  );
}

class _LibraryData {
  _LibraryData(this.trails);

  List<Trail> trails;
  int builds = 0;
  MapStubLibrary? live;
}

/// The library of the signed-in account, without a store behind it.
class MapStubLibrary extends TrailLibraryNotifier {
  MapStubLibrary(List<Trail> trails) : _data = _LibraryData(trails);

  MapStubLibrary._(this._data);

  final _LibraryData _data;

  /// A new notifier on the same trails, for `overrideWith`. The provider is
  /// released while nothing watches the library and built again later, and a
  /// notifier instance cannot be built twice.
  MapStubLibrary create() => MapStubLibrary._(_data);

  /// How often the library was built, by any notifier on these trails.
  int get builds => _data.builds;

  @override
  List<Trail> build() {
    _data.builds++;
    _data.live = this;
    ref.onDispose(() {
      if (_data.live == this) _data.live = null;
    });
    return _data.trails;
  }

  void replace(List<Trail> trails) {
    _data.trails = trails;
    _data.live?.state = trails;
  }
}

/// The banner that takes the search bar's place while offline.
final offlineBanner = find.byType(WandererOfflineBanner);

/// Any offline icon.
final offlineIconFinder = find.byWidgetPredicate(
  (widget) => widget is FaIcon && widget.icon == offlineIcon.data,
);

/// [finder] restricted to the trail sheet.
Finder inSheet(Finder finder) => find.descendant(
  of: find.byKey(const ValueKey('trail_sheet')),
  matching: finder,
);

/// A trail as the library holds it: read from the device and synced.
Trail libraryTrail(
  String id, {
  double? lat,
  double? lon,
  String? name,
  DateTime? created,
}) => Trail(
  id: id,
  name: name ?? 'Trail $id',
  lat: lat,
  lon: lon,
  created: created ?? DateTime(2024),
  updated: created ?? DateTime(2024),
  isLocal: true,
  syncState: TrailSyncState.synced,
);

class MapNoCategories extends CategoryNotifier {
  @override
  Future<List<Category>> build() async => const [];
}

class MapStubSources extends MapStyleSourcesNotifier {
  @override
  Future<MapStyleSources> build() async => const MapStyleSources(
    tileUrl: 'https://tiles.example/{z}/{x}/{y}.pbf',
    glyphUrl: 'https://tiles.example/{fontstack}/{range}.pbf',
    spriteUrl: 'https://tiles.example/sprites',
  );
}

final testMapStyle = jsonEncode({
  'version': 8,
  'sources': {
    'protomaps': {
      'type': 'vector',
      'tiles': ['http://127.0.0.1:1/vector/{z}/{x}/{y}.pbf'],
    },
  },
  'layers': <Object>[],
});

final defaultMapLibrary = [
  libraryTrail('pair-a', lat: 47.0, lon: 11.0, name: 'Pair A'),
  libraryTrail('pair-b', lat: 47.0001, lon: 11.0001, name: 'Pair B'),
  libraryTrail('solo', lat: 46.5, lon: 10.5, name: 'Solo'),
  libraryTrail('', lat: 47.5, lon: 11.5, name: 'Unsynced capture'),
  libraryTrail('no-lat', name: 'No position'),
];

/// A pumped [MapScreen] on a fake native map that lays out its children.
class MapTab {
  MapTab(
    this.tester,
    this.container,
    this.backend,
    this.platform,
    this.stub,
    this.router,
  );

  final WidgetTester tester;
  final ProviderContainer container;
  final MapBackend backend;
  final FakeMapPlatform platform;
  final MapStubLibrary stub;
  final GoRouter router;

  FakeMapState get map => platform.map;

  AppLocalizations get l10n =>
      AppLocalizations.of(tester.element(find.byType(MapScreen)))!;

  String get location => router.state.uri.toString();

  /// The ids of the trail rows the sheet has built, top to bottom.
  List<String> get rowIds => tester
      .widgetList<TrailCard>(find.byType(TrailCard))
      .map((card) => card.trail.id)
      .toList();

  /// The trail shown on the selected card, or null when there is none.
  TrailSummary? get selected => tester
      .widgetList<TrailListItem>(find.byType(TrailListItem))
      .map((card) => card.trail)
      .firstOrNull;

  /// Whether the sheet is hidden behind a selection.
  bool get sheetHidden => tester
      .widget<IgnorePointer>(find.byKey(const ValueKey('trail_sheet')))
      .ignoring;

  /// How many single-trail requests the server received.
  int get trailFetches => backend.requests
      .where((p) => p.startsWith('/api/v1/trail/') && !p.endsWith('/filter'))
      .length;

  /// The route lines the map has been given to draw.
  List<ml.Layer> get lines => map.widget.layers;

  /// Taps the [index]th trail marker on the map.
  Future<void> tapMarker([int index = 0]) async {
    await tester.tapAt(
      tester.getCenter(find.byType(MapMarkerGestures).at(index)),
    );
    await settle();
  }

  /// Whether the result list in the sheet shows its loading skeleton.
  bool get sheetIsSkeleton => tester
      .widget<SkeletonizerScope>(
        find.descendant(
          of: find.byType(DraggableScrollableSheet),
          matching: find.byType(SkeletonizerScope),
        ),
      )
      .enabled;

  /// Moves the visible area of the fake map and lets the map report that it
  /// stopped.
  Future<void> panTo(ml.LngLatBounds region, {double zoom = 9}) async {
    map.visibleRegion = region;
    map.cameraNow = ml.MapCamera(
      center: ml.Geographic(
        lat: (region.latitudeNorth + region.latitudeSouth) / 2,
        lon: (region.longitudeEast + region.longitudeWest) / 2,
      ),
      zoom: zoom,
      bearing: 30,
      pitch: 20,
    );
    map.emit(const ml.MapEventCameraIdle());
    await settle();
  }

  /// Lets the debounce of a started search pass and the search finish, and
  /// the sheet finish its switch from the skeleton to the rows.
  Future<void> settle() async {
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> goOffline() async {
    container.read(onlineStatusProvider.notifier).markOffline();
    await tester.pump();
  }

  Future<void> goOnline() async {
    container.read(onlineStatusProvider.notifier).markOnline();
    await tester.pump();
  }

  Map<String, dynamic> get lastClusterWrite {
    final write = map.fakeStyle.geoJsonUpdates.lastWhere(
      (u) => u.id == kClusterSourceId,
    );
    return jsonDecode(write.data) as Map<String, dynamic>;
  }

  List<Map<String, dynamic>> featuresOf(Map<String, dynamic> collection) =>
      (collection['features'] as List).cast<Map<String, dynamic>>();
}

Future<MapTab> openMapTab(
  WidgetTester tester, {
  bool online = true,
  bool holdClusterSearch = false,
  bool holdTrailSearch = false,
  bool holdFilter = false,
  List<Trail>? library,
  LocationMarkerPosition? position,
  List<Map<String, dynamic>> hits = const [],
  List<Map<String, dynamic>> features = const [],
  Map<String, String> storedLines = const {},
  String? styleJson,

  /// A style that is still being loaded; the map is not mounted until it
  /// completes.
  Future<String>? style,
}) async {
  tester.view.physicalSize = const Size(1080, 4000);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);

  final platform = FakeMapPlatform.install(renderChildren: true);
  final backend = MapBackend();
  backend.healthStatus = 503;
  backend.trailHits = hits;
  backend.clusterFeatures = features;
  if (holdClusterSearch) backend.holdClusterSearch = Completer<void>();
  if (holdTrailSearch) backend.holdTrailSearch = Completer<void>();
  if (holdFilter) backend.holdFilter = Completer<void>();
  final stub = MapStubLibrary(library ?? defaultMapLibrary);
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      apiProvider.overrideWith(() => MapStubApi(backend)),
      authProvider.overrideWith(MapStubSignedInAuth.new),
      trailLibraryProvider.overrideWith(stub.create),
      storedTrailPolylineProvider.overrideWith((ref, id) => storedLines[id]),
      mapStyleJsonProvider.overrideWith((ref) {
        final pending = style;
        if (pending != null) return pending;
        return styleJson ?? testMapStyle;
      }),
      mapStyleSourcesProvider.overrideWith(MapStubSources.new),
      settingsProvider.overrideWithValue(null),
      categoryProvider.overrideWith(MapNoCategories.new),
      subcategoryProvider.overrideWithValue(const <Subcategory>[]),
      unitProvider.overrideWithValue('metric'),
      liveLocationProvider.overrideWith(
        (ref) => Stream<LocationMarkerPosition?>.multi((controller) {
          if (position != null) controller.add(position);
        }),
      ),
    ],
  );
  addTearDown(container.dispose);
  if (!online) container.read(onlineStatusProvider.notifier).markOffline();

  Widget page(String text) => Scaffold(body: Text(text));
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => const Scaffold(
          body: MapScreen(
            initialCenter: ml.Geographic(lat: 47, lon: 11),
            initialZoom: 9,
          ),
        ),
      ),
      GoRoute(path: '/search', builder: (_, _) => page('search')),
      GoRoute(path: '/trail/filter', builder: (_, _) => page('filter')),
      GoRoute(path: '/trail/sort', builder: (_, _) => page('sort')),
      GoRoute(
        path: '/trail/local/:localId',
        builder: (_, state) => page('local ${state.pathParameters['localId']}'),
      ),
      GoRoute(
        path: '/trail/:id',
        builder: (_, state) => page('trail ${state.pathParameters['id']}'),
      ),
    ],
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    ),
  );
  final tab = MapTab(tester, container, backend, platform, stub, router);
  await tab.settle();
  return tab;
}
