import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/components/base/trail_collection_map.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/models/subcategory.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/foreground_position_stream_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/map_style_json_provider.dart';
import 'package:wanderer/provider/map_style_sources_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/profile/profile_provider.dart';
import 'package:wanderer/provider/settings_provider.dart';
import 'package:wanderer/provider/trail/category_provider.dart';
import 'package:wanderer/provider/trail/profile_trail_bounding_box_provider.dart';
import 'package:wanderer/provider/trail/subcategory_provider.dart';
import 'package:wanderer/routes/profile_trail_map_screen.dart';

import '../components/map/fake_map_platform.dart';
import 'map_test_support.dart';

class _StubProfile extends ProfileNotifier {
  @override
  Future<Actor> build(String handle) async => Actor(
    id: 'actor-id',
    collectionId: 'activitypub_actors',
    collectionName: 'activitypub_actors',
    created: DateTime(2024),
    updated: DateTime(2024),
    username: 'tester',
    preferredUsername: 'tester',
    iri: 'https://server.example/u/tester',
    inbox: '',
    publicKey: '',
    lastFetched: '',
    user: 'user-id',
  );
}

class _ProfileMap {
  _ProfileMap(this.tester, this.container, this.backend, this.platform);

  final WidgetTester tester;
  final ProviderContainer container;
  final MapBackend backend;
  final FakeMapPlatform platform;

  FakeMapState get map => platform.map;

  /// How often the camera was fitted. The fake camera never moves, so one fit
  /// is retried until the attempts run out.
  bool get fitted => map.cameraCalls.contains('fitBounds');

  /// Lets the debounce of a started search pass and the search finish.
  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
  }

  Future<void> goOffline() async {
    container.read(onlineStatusProvider.notifier).markOffline();
    await tester.pump();
    await settle();
  }

  /// Turns the status true on its own, the way a network change does, without
  /// the retry button.
  Future<void> goOnline() async {
    container.read(onlineStatusProvider.notifier).markOnline();
    await tester.pump();
    await settle();
  }
}

Future<_ProfileMap> _open(WidgetTester tester, {bool online = true}) async {
  tester.view.physicalSize = const Size(1080, 2000);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);

  final platform = FakeMapPlatform.install();
  final backend = MapBackend();
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      apiProvider.overrideWith(() => MapStubApi(backend)),
      authProvider.overrideWith(MapStubAuth.new),
      profileProvider('@tester').overrideWith(_StubProfile.new),
      profileTrailBoundingBoxProvider('@tester').overrideWith(
        (ref) async => const TrailBoundingBox(
          maxLat: 48,
          minLat: 46,
          maxLon: 12,
          minLon: 10,
          hasTrails: true,
        ),
      ),
      mapStyleJsonProvider.overrideWith((ref) => testMapStyle),
      mapStyleSourcesProvider.overrideWith(MapStubSources.new),
      settingsProvider.overrideWithValue(null),
      categoryProvider.overrideWith(MapNoCategories.new),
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
        home: const ProfileTrailMapScreen(handle: '@tester'),
      ),
    ),
  );
  final profileMap = _ProfileMap(tester, container, backend, platform);
  await profileMap.settle();
  return profileMap;
}

/// The screen calls ref.invalidate in dispose(), which Riverpod rejects as an
/// unsafe use of ref. Unmounting it inside the test, while the container is
/// still alive, keeps that error from failing the test in the framework's own
/// teardown.
void _test(String name, Future<void> Function(WidgetTester tester) body) {
  testWidgets(name, (tester) async {
    try {
      await body(tester);
    } finally {
      await tester.pumpWidget(const SizedBox());
      tester.takeException();
    }
  });
}

void main() {
  _test('opened online, the map fits the profile and searches once', (
    tester,
  ) async {
    final screen = await _open(tester);

    expect(find.byType(TrailCollectionMap), findsOneWidget);
    expect(screen.fitted, isTrue);
    expect(screen.backend.count(clusterPath), 1);
    expect(screen.backend.count(trailPath), 1);
  });

  _test('opened offline, the connection returning by itself fits the '
      'map and searches', (tester) async {
    final screen = await _open(tester, online: false);
    expect(screen.backend.searches, 0);

    await screen.goOnline();

    expect(screen.fitted, isTrue);
    expect(screen.backend.count(clusterPath), 1);
    expect(screen.backend.count(trailPath), 1);
  });

  _test('losing the connection and getting it back by itself fits the '
      'remounted map and searches again', (tester) async {
    final screen = await _open(tester);
    final first = screen.map;
    expect(screen.backend.searches, 2);
    await screen.goOffline();

    await screen.goOnline();

    expect(screen.platform.created, hasLength(2));
    expect(screen.map, isNot(same(first)));
    expect(screen.fitted, isTrue);
    expect(screen.backend.count(clusterPath), 2);
    expect(screen.backend.count(trailPath), 2);
  });
}
