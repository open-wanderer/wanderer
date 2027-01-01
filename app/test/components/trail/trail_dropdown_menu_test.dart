// The delete gate test (`trail_dropdown_delete_gate_test.dart`) greps the
// SOURCE TEXT of `trail_dropdown.dart`, so it once stayed green while the
// menu it described could not be opened at all in the running app:
// `TrailDropdown` is instantiated in exactly one place,
// `trail_detail_screen.dart`, which the own-trails list diverted away from
// for every unsynced trail. The delete gating and the download hiding
// shipped with no automated signal that they were live.
//
// This file is the missing signal: it mounts a real `TrailDropdown` inside an
// `AppBar` (matching its only real call site), opens the real
// `PopupMenuButton`, and asserts on the rendered `PopupMenuItem`s -- it fails
// if an item is absent when it shouldn't be, disabled/enabled the wrong way,
// or shows the wrong confirmation copy. No assertion here reads the source
// text of any lib file.

import 'dart:async';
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
import 'package:wanderer/provider/welcome/server_compatibility_provider.dart';
import 'package:wanderer/provider/trail/local_trail_provider.dart';
import 'package:wanderer/provider/trail/trail_download_state_provider.dart';
import 'package:wanderer/provider/trail/trail_sync_provider.dart';

/// Copied from `test/routes/settings_account_screen_test.dart` -- a stub
/// `Auth` notifier returning a fixture user synchronously so `_canEditTrail`
/// resolves without touching ObjectBox or the network. `actorId` matches
/// this file's fixtures' `author` field so Edit renders.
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

/// Copied from `test/components/trail/sync_status_chip_test.dart` -- a stub
/// `TrailSync` notifier returning a caller-supplied in-flight set.
class _StubTrailSync extends TrailSync {
  _StubTrailSync(this._initial);

  final Set<String> _initial;

  @override
  Set<String> build() => _initial;
}

/// Stub for the `keepAlive` download-state notifier -- a plain caller-
/// supplied `Set<String>` of currently-downloading trail ids.
class _StubDownloadingTrailIds extends DownloadingTrailIds {
  _StubDownloadingTrailIds(this._initial);

  final Set<String> _initial;

  @override
  Set<String> build() => _initial;
}

/// Copied from `test/provider/trail/trail_filter_fallback_test.dart` -- the
/// `_StubApi` + Dio-override pattern for making a network call fail
/// deterministically in a test, without touching the placeholder-host `Api`
/// notifier's real `build()`.
class _StubApi extends Api {
  _StubApi(this._dio);

  final Dio _dio;

  @override
  Dio build() => _dio;
}

/// Always throws a connection error -- used to make `fetchServerTrail` fail
/// deterministically for the edit-refusal test, without a real
/// network dependency.
class _FailingAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    throw DioException.connectionError(
      requestOptions: options,
      reason: 'simulated offline',
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Answers every request only once [response] completes -- a slow server.
class _PendingAdapter implements HttpClientAdapter {
  final response = Completer<ResponseBody>();
  int requests = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requests++;
    return response.future;
  }

  @override
  void close({bool force = false}) {}
}

Widget _harness(
  Trail trail, {
  Set<String> inFlight = const {},
  Set<String> downloading = const {},
  // A plain constructor bool -- both menu branches are
  // reachable through this harness with zero ObjectBox `Store` involvement.
  bool availableOffline = false,
  // When supplied, overrides `apiProvider` so `fetchServerTrail`
  // fails deterministically -- only the refusal test needs this.
  Dio? api,
  // Whether THIS account owns `trail.localId` as a live,
  // not-yet-uploaded capture. Defaults to false (the common case: a plain
  // downloaded/server trail owns nothing local).
  bool ownLiveCapture = false,
}) {
  return ProviderScope(
    overrides: [
      authProvider.overrideWith(_StubAuth.new),
      trailSyncProvider.overrideWith(() => _StubTrailSync(inFlight)),
      downloadingTrailIdsProvider.overrideWith(
        () => _StubDownloadingTrailIds(downloading),
      ),
      if (api != null) apiProvider.overrideWith(() => _StubApi(api)),
      // The elevation item has its own tests.
      terrainElevationAvailableProvider.overrideWithValue(false),
      // This override is MANDATORY on every harness mount, not merely
      // available. `TrailDropdown` reads
      // `ownLiveCaptureProvider(trail.localId)` unconditionally in build();
      // without an override here that watch would reach `objectBoxProvider`,
      // whose `build()` throws `UnimplementedError` -- there is no ObjectBox
      // `Store` set up under this widget-test harness.
      ownLiveCaptureProvider(trail.localId).overrideWithValue(ownLiveCapture),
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
      // Mounting inside an AppBar matches the only real call site
      // (trail_detail_screen.dart:98) and gives PopupMenuButton the anchor
      // it expects.
      home: Scaffold(
        appBar: AppBar(
          actions: [
            TrailDropdown(trail: trail, availableOffline: availableOffline),
          ],
        ),
        // TrailDropdown's own build() only watches downloadingTrailIdsProvider
        // and trailSyncProvider eagerly; authProvider is read lazily, inside
        // _canEditTrail/_allowDelete, which only run when the popup menu's
        // itemBuilder fires. Since @riverpod providers build lazily on first
        // read, an unprimed authProvider is still AsyncLoading (.value ==
        // null) at that exact moment, so Edit/Delete would render as absent
        // on the very first menu open. In the real app this is a non-issue:
        // `trail_panel.dart` (rendered on the same screen as TrailDropdown,
        // see trail_detail_screen.dart) already watches authProvider via
        // `.requireValue!` -- it only renders once auth has resolved, which
        // primes the provider well before the dropdown is ever tapped. This
        // inert Consumer reproduces that priming instead of the app's real
        // widget (which needs a full trail fixture and other scaffolding).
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
  // Let the (async) _StubAuth.build() future resolve and propagate before
  // interacting -- otherwise _canEditTrail/_allowDelete read a still-loading
  // AsyncValue whose .value is null.
  await tester.pump();
  await tester.tap(find.byType(PopupMenuButton<TrailAction>));
  await tester.pumpAndSettle();
}

void main() {
  // lat/lon set so the `directions` entry renders enabled and does not skew
  // a disabled-item assertion.
  final unsynced = Trail.empty().copyWith(
    id: '',
    localId: 'local-1-0',
    author: 'actor-id',
    name: 'Unsynced Trail',
    syncState: TrailSyncState.pending,
    lat: 1,
    lon: 1,
  );
  final synced = Trail.empty().copyWith(
    id: 'server-1',
    author: 'actor-id',
    name: 'Synced Trail',
    syncState: TrailSyncState.synced,
    lat: 1,
    lon: 1,
  );
  // An unsynced trail with no local handle at all -- the shape
  // `retireUploadedLocalTrail`'s demote branch and `TrailDownloadService`'s
  // carry-forward can both produce for a row that already has a real
  // server id. The confirm dialog and the executor must agree it is a
  // server-routed delete, not the (silently no-op) un-download path.
  final unsyncedNoLocalHandle = Trail.empty().copyWith(
    id: 'server-2',
    localId: null,
    author: 'actor-id',
    name: 'Unsynced, No Local Handle',
    syncState: TrailSyncState.pending,
    lat: 1,
    lon: 1,
  );
  // A synced fixture NOT authored by the stub user (`actor-id`) --
  // pins the phase's thesis that destructive availability follows
  // authorship, not provenance, so a cached model can no longer arm a
  // server delete.
  final syncedOtherAuthor = Trail.empty().copyWith(
    id: 'server-3',
    author: 'someone-elses-actor-id',
    name: 'Someone Elses Trail',
    syncState: TrailSyncState.synced,
    lat: 1,
    lon: 1,
  );
  // The overlap row once claimed to be impossible: it could not
  // exist -- `TrailDownloadService`'s carry-forward (`trail_download_
  // service.dart:210-215`) writes a re-download into an existing capture
  // row, which `TrailEntity.id`'s `@Unique(onConflict: replace)` guarantees
  // is the SAME row, not a second one. `author` deliberately does NOT match
  // the stub user's `actorId` ('actor-id'): this fixture is account B
  // looking at account A's still-unsynced capture that B has downloaded.
  final unsyncedButDownloaded = Trail.empty().copyWith(
    id: 'server-4',
    localId: 'local-2-0',
    author: 'someone-elses-actor-id',
    name: 'Unsynced, Also Downloaded',
    syncState: TrailSyncState.pending,
    lat: 1,
    lon: 1,
  );

  testWidgets('An unsynced trail hides Download and "Available offline", but '
      'shows Show on map, Edit and Delete', (tester) async {
    await tester.pumpWidget(_harness(unsynced, ownLiveCapture: true));
    await _openMenu(tester);

    expect(find.text('Download'), findsNothing);
    expect(find.text('Available offline'), findsNothing);
    expect(find.text('Show on map'), findsOneWidget);
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
  });

  testWidgets(
    'Control: a synced trail DOES show Download -- proves the previous '
    'assertion is about sync state, not a harness that renders nothing',
    (tester) async {
      await tester.pumpWidget(_harness(synced));
      await _openMenu(tester);

      expect(find.text('Download'), findsOneWidget);
    },
  );

  testWidgets(
    'Deleting an unsynced trail shows the unrecoverable confirm copy',
    (tester) async {
      await tester.pumpWidget(_harness(unsynced, ownLiveCapture: true));
      await _openMenu(tester);

      await tester.tap(
        find.widgetWithText(PopupMenuItem<TrailAction>, 'Delete'),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(
          "Delete this trail? It hasn't been uploaded yet, so this can't be undone.",
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'Do you really want to delete this trail? This action cannot be undone.',
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Control: deleting a synced trail shows the reversible confirm copy',
    (tester) async {
      await tester.pumpWidget(_harness(synced));
      await _openMenu(tester);

      await tester.tap(
        find.widgetWithText(PopupMenuItem<TrailAction>, 'Delete'),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Do you really want to delete this trail? This action cannot be undone.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('Delete is disabled while the unsynced trail is mid-drain', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(unsynced, inFlight: {'local-1-0'}, ownLiveCapture: true),
    );
    await _openMenu(tester);

    final deleteItem = tester.widget<PopupMenuItem<TrailAction>>(
      find.widgetWithText(PopupMenuItem<TrailAction>, 'Delete'),
    );
    expect(deleteItem.enabled, isFalse);
  });

  testWidgets(
    'Show on map is enabled for an unsynced trail -- trailMapLocation '
    'resolves it to /trail/local/local-1-0/map, a real route',
    (tester) async {
      await tester.pumpWidget(_harness(unsynced, ownLiveCapture: true));
      await _openMenu(tester);

      final openItem = tester.widget<PopupMenuItem<TrailAction>>(
        find.widgetWithText(PopupMenuItem<TrailAction>, 'Show on map'),
      );
      expect(openItem.enabled, isTrue);
    },
  );

  testWidgets('An unsynced trail with localId: null and a real server id shows '
      'the reversible delete_trail_confirm copy -- the confirm dialog and the '
      'now-server-routed executor agree', (tester) async {
    await tester.pumpWidget(_harness(unsyncedNoLocalHandle));
    await _openMenu(tester);

    await tester.tap(find.widgetWithText(PopupMenuItem<TrailAction>, 'Delete'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Do you really want to delete this trail? This action cannot be undone.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        "Delete this trail? It hasn't been uploaded yet, so this can't be undone.",
      ),
      findsNothing,
    );
  });

  testWidgets(
    'A synced trail\'s menu is unchanged -- control case for the fix',
    (tester) async {
      await tester.pumpWidget(_harness(synced));
      await _openMenu(tester);

      expect(find.text('Download'), findsOneWidget);
      expect(find.text('Show on map'), findsOneWidget);
      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
    },
  );

  testWidgets('A downloaded trail shows Update and Remove, not Download', (
    tester,
  ) async {
    await tester.pumpWidget(_harness(synced, availableOffline: true));
    await _openMenu(tester);

    expect(find.text('Update'), findsOneWidget);
    expect(find.text('Remove'), findsOneWidget);
    expect(find.text('Download'), findsNothing);
  });

  testWidgets('The downloaded Update item carries the translated "Available '
      'offline" status -- proving the status did not simply vanish with the '
      'old inert item', (tester) async {
    await tester.pumpWidget(_harness(synced, availableOffline: true));
    await _openMenu(tester);

    expect(find.text('Available offline'), findsOneWidget);
  });

  testWidgets('Control: a not-downloaded trail shows Download, not Update or '
      'Remove', (tester) async {
    await tester.pumpWidget(_harness(synced, availableOffline: false));
    await _openMenu(tester);

    expect(find.text('Download'), findsOneWidget);
    expect(find.text('Update'), findsNothing);
    expect(find.text('Remove'), findsNothing);
  });

  testWidgets('A trail the hiker authored AND downloaded shows BOTH Remove and '
      'Delete -- independent axes; there is today no way to delete your own '
      'trail from the server once it is in your library', (tester) async {
    await tester.pumpWidget(_harness(synced, availableOffline: true));
    await _openMenu(tester);

    expect(find.text('Remove'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
  });

  testWidgets('A downloaded trail authored by someone else shows Remove but '
      'not Delete -- destructive availability follows authorship, not '
      'provenance, so a cached model can no longer arm a server delete', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(syncedOtherAuthor, availableOffline: true),
    );
    await _openMenu(tester);

    expect(find.text('Remove'), findsOneWidget);
    expect(find.text('Delete'), findsNothing);
  });

  testWidgets('Tapping Remove on a downloaded trail shows the un-download '
      'confirm copy, never the delete confirm copy -- the two flows must '
      'never share copy', (tester) async {
    await tester.pumpWidget(_harness(synced, availableOffline: true));
    await _openMenu(tester);

    await tester.tap(find.widgetWithText(PopupMenuItem<TrailAction>, 'Remove'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        "This removes the downloaded copy from this device. The trail "
        "itself is not deleted — you'll need to download it again to use "
        "it offline.",
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'Do you really want to delete this trail? This action cannot be undone.',
      ),
      findsNothing,
    );
  });

  testWidgets('Edit refuses with a toast when the server copy cannot be '
      'fetched, and never navigates', (tester) async {
    final failingDio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
      ..httpClientAdapter = _FailingAdapter();

    await tester.pumpWidget(_harness(synced, api: failingDio));
    await _openMenu(tester);

    // A push would throw against this harness's `GoRouter`-less
    // `MaterialApp`, so a passing tap is itself evidence no navigation
    // occurred -- but assert the toast explicitly rather than relying on
    // absence of an exception.
    await tester.tap(find.widgetWithText(PopupMenuItem<TrailAction>, 'Edit'));
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(TrailDropdown)),
    );
    final toasts = container.read(toastProvider);

    expect(toasts, hasLength(1));
    expect(toasts.single.type, ToastType.warning);
    expect(
      toasts.single.text,
      'Editing works on the server copy of this trail. Connect to the '
      'internet to edit it.',
    );

    // Toast.add() schedules a 4s self-removal timer -- flush it before the
    // widget tree is disposed, or the test binding's pending-timer
    // invariant check fails the test.
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Account B, looking at the overlap row, is offered Remove '
      'and Update but never Delete or Download -- this is the state Phase '
      'was once claimed to be impossible', (tester) async {
    await tester.pumpWidget(
      _harness(
        unsyncedButDownloaded,
        availableOffline: true,
        ownLiveCapture: false,
      ),
    );
    await _openMenu(tester);

    expect(find.text('Delete'), findsNothing);
    expect(find.text('Remove'), findsOneWidget);
    expect(find.text('Update'), findsOneWidget);
    expect(find.text('Download'), findsNothing);
  });

  testWidgets('Control: account A, the owner of the same overlap row\'s '
      'local capture, is offered Delete but never Remove', (tester) async {
    await tester.pumpWidget(
      _harness(
        unsyncedButDownloaded,
        availableOffline: true,
        ownLiveCapture: true,
      ),
    );
    await _openMenu(tester);

    expect(find.text('Delete'), findsOneWidget);
    expect(find.text('Remove'), findsNothing);
  });

  testWidgets('offers the lists of any trail that is uploaded', (tester) async {
    for (final (trail, offered) in [
      (synced, true),
      (syncedOtherAuthor, true),
      (unsynced, false),
      (unsyncedNoLocalHandle, false),
    ]) {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(_harness(trail));
      await _openMenu(tester);
      expect(find.text('Directions'), findsOneWidget);
      expect(
        find.text('Manage lists'),
        offered ? findsOneWidget : findsNothing,
        reason: trail.name,
      );
    }
  });

  testWidgets('offers to share only own trails that are uploaded', (
    tester,
  ) async {
    for (final (trail, offered) in [
      (synced, true),
      (syncedOtherAuthor, false),
      (unsynced, false),
      (unsyncedNoLocalHandle, false),
    ]) {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(_harness(trail));
      await _openMenu(tester);
      expect(find.text('Directions'), findsOneWidget);
      expect(
        find.text('Share'),
        offered ? findsOneWidget : findsNothing,
        reason: trail.name,
      );
    }
  });

  testWidgets('offers to export every trail with a route', (tester) async {
    for (final (trail, offered) in [
      (syncedOtherAuthor.copyWith(gpx: 'track.gpx'), true),
      (unsynced.copyWith(expand: const TrailExpand(gpxData: '<gpx/>')), true),
      (synced.copyWith(gpx: '', expand: null), false),
    ]) {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(_harness(trail));
      await _openMenu(tester);
      expect(
        find.text('Export'),
        offered ? findsOneWidget : findsNothing,
        reason: trail.name,
      );
    }
  });

  group('while the server is deleting', () {
    late _PendingAdapter adapter;

    Future<void> startDelete(WidgetTester tester) async {
      adapter = _PendingAdapter();
      final dio = Dio(BaseOptions(baseUrl: 'https://example.com'))
        ..httpClientAdapter = adapter;
      await tester.pumpWidget(_harness(synced, api: dio));

      // Put the menu on a pushed screen, so that leaving it is observable.
      final home = tester.widget<MaterialApp>(find.byType(MaterialApp)).home!;
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(
        navigator.pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Previous screen')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => home)));
      await tester.pumpAndSettle();

      await _openMenu(tester);
      await tester.tap(
        find.widgetWithText(PopupMenuItem<TrailAction>, 'Delete'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('the dialog shows a spinner, then leaves the screen', (
      tester,
    ) async {
      await startDelete(tester);

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      for (final button in tester.widgetList<TextButton>(
        find.byType(TextButton),
      )) {
        expect(button.onPressed, isNull);
      }

      adapter.response.complete(ResponseBody.fromString('', 204));
      await tester.pumpAndSettle();

      expect(adapter.requests, 1);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Previous screen'), findsOneWidget);
    });

    testWidgets('a failed delete closes the dialog, stays on the screen and '
        'reports the error', (tester) async {
      await startDelete(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AlertDialog)),
      );

      adapter.response.complete(ResponseBody.fromString('', 500));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(TrailDropdown), findsOneWidget);
      expect(container.read(toastProvider).single.text, 'Error deleting trail');
      // Lets the toast's dismiss timer run out.
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a user who dismissed the dialog and left is not sent back '
        'another screen', (tester) async {
      await startDelete(tester);
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));

      await tester.tapAt(const Offset(5, 300));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);

      navigator.pop();
      await tester.pumpAndSettle();
      unawaited(
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Next screen')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      adapter.response.complete(ResponseBody.fromString('', 204));
      await tester.pumpAndSettle();

      expect(find.text('Next screen'), findsOneWidget);
    });
  });
}
