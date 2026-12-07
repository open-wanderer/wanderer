// Stub shapes are duplicated from `trail_dropdown_menu_test.dart` because test
// files do not import each other.

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/components/trail/trail_dropdown.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/provider/trail/local_trail_provider.dart';
import 'package:wanderer/provider/trail/trail_download_state_provider.dart';
import 'package:wanderer/provider/trail/trail_sync_provider.dart';

class _StubAuth extends Auth {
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

class _StubTrailSync extends TrailSync {
  @override
  Set<String> build() => const {};
}

class _StubDownloadingTrailIds extends DownloadingTrailIds {
  @override
  Set<String> build() => const {};
}

class _StubApi extends Api {
  _StubApi(this._dio);

  final Dio _dio;

  @override
  Dio build() => _dio;
}

class _ElevationAdapter implements HttpClientAdapter {
  _ElevationAdapter({
    this.stateStatus = 200,
    this.terrainAvailable = true,
    this.correctable = true,
    this.terrain = false,
    this.fileHeights = true,
    this.correctStatus = 200,
    this.correctBody = const {
      'id': 'abc123def456ghi',
      'elevation_gain': 100,
      'elevation_loss': 90,
      'terrain': true,
      'file_heights': true,
    },
  });

  final int stateStatus;
  final bool terrainAvailable;
  final bool correctable;
  final bool terrain;
  final bool fileHeights;
  final int correctStatus;
  final Map<String, Object?> correctBody;
  final List<RequestOptions> requests = [];

  List<RequestOptions> get stateRequests =>
      requests.where((r) => r.path == '/elevation/state').toList();
  List<RequestOptions> get correctRequests =>
      requests.where((r) => r.path == '/elevation/correct').toList();

  ResponseBody _json(int status, Object body) => ResponseBody.fromString(
    jsonEncode(body),
    status,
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
    requests.add(options);
    if (options.path == '/elevation/state') {
      if (stateStatus != 200) return _json(stateStatus, {'message': 'x'});
      final ids = (options.data as Map)['ids'] as List;
      return _json(200, {
        'terrain_available': terrainAvailable,
        'records': {
          for (final id in ids)
            id: {
              'correctable': correctable,
              'terrain': terrain,
              'file_heights': fileHeights,
            },
        },
      });
    }
    if (options.path == '/elevation/correct') {
      return _json(correctStatus, correctBody);
    }
    return _json(404, {'message': 'not found'});
  }

  @override
  void close({bool force = false}) {}
}

Dio _dioWith(_ElevationAdapter adapter) =>
    Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
      ..httpClientAdapter = adapter;

Widget _harness(Trail trail, _ElevationAdapter adapter) {
  return ProviderScope(
    overrides: [
      authProvider.overrideWith(_StubAuth.new),
      trailSyncProvider.overrideWith(_StubTrailSync.new),
      downloadingTrailIdsProvider.overrideWith(_StubDownloadingTrailIds.new),
      apiProvider.overrideWith(() => _StubApi(_dioWith(adapter))),
      ownLiveCaptureProvider(trail.localId).overrideWithValue(false),
    ],
    child: MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      home: Scaffold(
        appBar: AppBar(actions: [TrailDropdown(trail: trail)]),
        // Primes authProvider as the real trail detail screen does.
        body: Consumer(
          builder: (context, ref, _) {
            ref.watch(authProvider);
            return const SizedBox.shrink();
          },
        ),
      ),
    ),
  );
}

Future<void> _openMenu(WidgetTester tester) async {
  // Dio hands the stub response over through stream and timer hops, which
  // only advance as the fake clock does.
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.tap(find.byType(PopupMenuButton<TrailAction>));
  await tester.pumpAndSettle();
}

List<TrailAction?> _menuValues(WidgetTester tester) => tester
    .widgetList<PopupMenuItem<TrailAction>>(
      find.byType(PopupMenuItem<TrailAction>),
    )
    .map((item) => item.value)
    .toList();

const updateText = 'Update elevation with terrain data';
const resetText = "Reset elevation data";

void main() {
  final own = Trail.empty().copyWith(
    id: 'abc123def456ghi',
    author: 'actor-id',
    name: 'Own Trail',
    syncState: TrailSyncState.synced,
    lat: 1,
    lon: 1,
  );
  final otherAuthor = own.copyWith(
    id: 'zzz123def456ghi',
    author: 'someone-elses-actor-id',
  );

  testWidgets('offers the terrain numbers directly below Edit', (tester) async {
    final adapter = _ElevationAdapter(terrain: false);
    await tester.pumpWidget(_harness(own, adapter));
    await _openMenu(tester);

    expect(find.text(updateText), findsOneWidget);
    expect(find.text(resetText), findsNothing);
    final values = _menuValues(tester);
    final edit = values.indexOf(TrailAction.edit);
    expect(edit, isNot(-1));
    expect(values.indexOf(TrailAction.elevation), edit + 1);
    expect(adapter.stateRequests, hasLength(1));
    expect(adapter.stateRequests.single.data, {
      'collection': 'trails',
      'ids': ['abc123def456ghi'],
    });
  });

  testWidgets('a corrected trail with file heights offers the file heights', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(own, _ElevationAdapter(terrain: true, fileHeights: true)),
    );
    await _openMenu(tester);

    expect(find.text(resetText), findsOneWidget);
    expect(find.text(updateText), findsNothing);
  });

  testWidgets('a corrected trail without file heights offers neither', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(own, _ElevationAdapter(terrain: true, fileHeights: false)),
    );
    await _openMenu(tester);

    expect(find.text('Edit'), findsOneWidget);
    expect(find.text(updateText), findsNothing);
    expect(find.text(resetText), findsNothing);
  });

  testWidgets('a non-correctable trail offers neither', (tester) async {
    await tester.pumpWidget(
      _harness(own, _ElevationAdapter(correctable: false)),
    );
    await _openMenu(tester);

    expect(find.text(updateText), findsNothing);
    expect(find.text(resetText), findsNothing);
  });

  testWidgets('terrain unavailable on the server offers neither', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(own, _ElevationAdapter(terrainAvailable: false)),
    );
    await _openMenu(tester);

    expect(find.text('Edit'), findsOneWidget);
    expect(find.text(updateText), findsNothing);
    expect(find.text(resetText), findsNothing);
  });

  testWidgets('a 404 from an older server offers neither', (tester) async {
    await tester.pumpWidget(_harness(own, _ElevationAdapter(stateStatus: 404)));
    await _openMenu(tester);

    expect(find.text('Edit'), findsOneWidget);
    expect(find.text(updateText), findsNothing);
    expect(find.text(resetText), findsNothing);
  });

  testWidgets("another author's trail offers neither and asks nothing", (
    tester,
  ) async {
    final adapter = _ElevationAdapter();
    await tester.pumpWidget(_harness(otherAuthor, adapter));
    await _openMenu(tester);

    expect(find.text('Edit'), findsNothing);
    expect(find.text(updateText), findsNothing);
    expect(find.text(resetText), findsNothing);
    expect(adapter.stateRequests, isEmpty);
  });

  testWidgets('tapping the item corrects the trail and shows the toast', (
    tester,
  ) async {
    final adapter = _ElevationAdapter(terrain: false);
    await tester.pumpWidget(_harness(own, adapter));
    await _openMenu(tester);

    await tester.tap(find.text(updateText));
    await tester.pumpAndSettle();

    expect(adapter.correctRequests, hasLength(1));
    expect(adapter.correctRequests.single.data, {
      'collection': 'trails',
      'id': 'abc123def456ghi',
      'direction': 'dem',
    });
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TrailDropdown)),
    );
    final toasts = container.read(toastProvider);
    expect(toasts, hasLength(1));
    expect(toasts.single.type, ToastType.success);
    expect(toasts.single.text, 'Elevation updated');

    // The toast schedules a self-removal timer; flush it before teardown.
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a corrected trail posts the file direction', (tester) async {
    final adapter = _ElevationAdapter(terrain: true, fileHeights: true);
    await tester.pumpWidget(_harness(own, adapter));
    await _openMenu(tester);

    await tester.tap(find.text(resetText));
    await tester.pumpAndSettle();

    expect(adapter.correctRequests.single.data['direction'], 'file');
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a 422 no_terrain_data answer shows the no-terrain text', (
    tester,
  ) async {
    final adapter = _ElevationAdapter(
      terrain: false,
      correctStatus: 422,
      correctBody: const {'message': 'no_terrain_data'},
    );
    await tester.pumpWidget(_harness(own, adapter));
    await _openMenu(tester);

    await tester.tap(find.text(updateText));
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(TrailDropdown)),
    );
    final toasts = container.read(toastProvider);
    expect(toasts, hasLength(1));
    expect(toasts.single.type, ToastType.warning);
    expect(
      toasts.single.text,
      'There is no usable terrain data for this track. Nothing was changed.',
    );
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('any other failure shows the generic text', (tester) async {
    final adapter = _ElevationAdapter(
      terrain: false,
      correctStatus: 502,
      correctBody: const {'message': 'terrain_failed'},
    );
    await tester.pumpWidget(_harness(own, adapter));
    await _openMenu(tester);

    await tester.tap(find.text(updateText));
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(TrailDropdown)),
    );
    expect(
      container.read(toastProvider).single.text,
      'The elevation could not be updated. Nothing was changed.',
    );
    await tester.pump(const Duration(seconds: 5));
  });
}
