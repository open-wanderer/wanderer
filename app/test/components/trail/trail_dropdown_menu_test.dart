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

import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/components/trail/trail_dropdown.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/models/report.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/models/viewer_block.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/moderation/blocked_users_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/provider/welcome/server_compatibility_provider.dart';
import 'package:wanderer/provider/trail/local_trail_provider.dart';
import 'package:wanderer/provider/trail/trail_download_state_provider.dart';
import 'package:wanderer/provider/trail/trail_sync_provider.dart';

import '../../provider/moderation/moderation_test_server.dart';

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

/// Records the unblock requests the menu sends and sends nothing.
class _RecordingBlockedUsers extends SettableBlockedUsers {
  _RecordingBlockedUsers([super.initial]);

  final List<({String actorId, String? blockId})> unblocks = [];

  @override
  Future<BlockOutcome> unblock(
    String actorId, {
    required String forAccount,
    String? blockId,
  }) async {
    unblocks.add((actorId: actorId, blockId: blockId));
    return BlockOutcome.done;
  }
}

/// Answers a block with a created block and records the unblock requests.
class _MakingBlockedUsers extends _RecordingBlockedUsers {
  @override
  Future<BlockResult> block(Actor actor, {required String forAccount}) async =>
      (
        outcome: BlockOutcome.done,
        block: const ViewerBlock(
          id: 'made00000000001',
          created: '2026-12-02 00:00:01.000Z',
        ),
      );
}

class _Offline extends OnlineStatus {
  @override
  bool build() => false;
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
  // The set the menu's block action runs against.
  BlockedUsers Function()? blockedUsers,
  bool online = true,
  bool noticeMenu = false,
  ValueChanged<ViewerBlock?>? onBlocked,
  VoidCallback? onUnblocked,
  // Receives what the report route was opened with. The menu then runs on a
  // router that has that route.
  void Function(Object? extra)? onReport,
}) {
  final home = Scaffold(
    appBar: AppBar(
      actions: [
        TrailDropdown(
          trail: trail,
          availableOffline: availableOffline,
          isBlockedNotice: noticeMenu,
          onBlocked: onBlocked,
          onUnblocked: onUnblocked,
        ),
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
  );
  const delegates = [
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ];
  return ProviderScope(
    overrides: [
      blockedUsersProvider.overrideWith(
        blockedUsers ?? SettableBlockedUsers.new,
      ),
      if (!online) onlineStatusProvider.overrideWith(_Offline.new),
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
    child: onReport == null
        ? MaterialApp(
            localizationsDelegates: delegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            // Mounting inside an AppBar matches the only real call site
            // (trail_detail_screen.dart:98) and gives PopupMenuButton the
            // anchor it expects.
            home: home,
          )
        : MaterialApp.router(
            localizationsDelegates: delegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            routerConfig: GoRouter(
              routes: [
                GoRoute(path: '/', builder: (context, state) => home),
                GoRoute(
                  path: '/report',
                  builder: (context, state) {
                    onReport(state.extra);
                    return const Scaffold(body: Text('report form'));
                  },
                ),
              ],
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

  testWidgets(
    'An unsynced trail hides Download and "Available offline", but '
    'shows Show on map, Edit and Delete',
    (tester) async {
      await tester.pumpWidget(_harness(unsynced, ownLiveCapture: true));
      await _openMenu(tester);

      expect(find.text('Download'), findsNothing);
      expect(find.text('Available offline'), findsNothing);
      expect(find.text('Show on map'), findsOneWidget);
      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
    },
  );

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

  testWidgets(
    'Delete is disabled while the unsynced trail is mid-drain',
    (tester) async {
      await tester.pumpWidget(
        _harness(unsynced, inFlight: {'local-1-0'}, ownLiveCapture: true),
      );
      await _openMenu(tester);

      final deleteItem = tester.widget<PopupMenuItem<TrailAction>>(
        find.widgetWithText(PopupMenuItem<TrailAction>, 'Delete'),
      );
      expect(deleteItem.enabled, isFalse);
    },
  );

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

  testWidgets(
    'An unsynced trail with localId: null and a real server id shows '
    'the reversible delete_trail_confirm copy -- the confirm dialog and the '
    'now-server-routed executor agree',
    (tester) async {
      await tester.pumpWidget(_harness(unsyncedNoLocalHandle));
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
      expect(
        find.text(
          "Delete this trail? It hasn't been uploaded yet, so this can't be undone.",
        ),
        findsNothing,
      );
    },
  );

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

  testWidgets(
    'A downloaded trail shows Update and Remove, not Download',
    (tester) async {
      await tester.pumpWidget(_harness(synced, availableOffline: true));
      await _openMenu(tester);

      expect(find.text('Update'), findsOneWidget);
      expect(find.text('Remove'), findsOneWidget);
      expect(find.text('Download'), findsNothing);
    },
  );

  testWidgets(
    'The downloaded Update item carries the translated "Available '
    'offline" status -- proving the status did not simply vanish with the '
    'old inert item',
    (tester) async {
      await tester.pumpWidget(_harness(synced, availableOffline: true));
      await _openMenu(tester);

      expect(find.text('Available offline'), findsOneWidget);
    },
  );

  testWidgets(
    'Control: a not-downloaded trail shows Download, not Update or '
    'Remove',
    (tester) async {
      await tester.pumpWidget(_harness(synced, availableOffline: false));
      await _openMenu(tester);

      expect(find.text('Download'), findsOneWidget);
      expect(find.text('Update'), findsNothing);
      expect(find.text('Remove'), findsNothing);
    },
  );

  testWidgets(
    'A trail the hiker authored AND downloaded shows BOTH Remove and '
    'Delete -- independent axes; there is today no way to delete your own '
    'trail from the server once it is in your library',
    (tester) async {
      await tester.pumpWidget(_harness(synced, availableOffline: true));
      await _openMenu(tester);

      expect(find.text('Remove'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
    },
  );

  testWidgets(
    'A downloaded trail authored by someone else shows Remove but '
    'not Delete -- destructive availability follows authorship, not '
    'provenance, so a cached model can no longer arm a server delete',
    (tester) async {
      await tester.pumpWidget(
        _harness(syncedOtherAuthor, availableOffline: true),
      );
      await _openMenu(tester);

      expect(find.text('Remove'), findsOneWidget);
      expect(find.text('Delete'), findsNothing);
    },
  );

  testWidgets(
    'Tapping Remove on a downloaded trail shows the un-download '
    'confirm copy, never the delete confirm copy -- the two flows must '
    'never share copy',
    (tester) async {
      await tester.pumpWidget(_harness(synced, availableOffline: true));
      await _openMenu(tester);

      await tester.tap(
        find.widgetWithText(PopupMenuItem<TrailAction>, 'Remove'),
      );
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
    },
  );

  testWidgets(
    'Edit refuses with a toast when the server copy cannot be '
    'fetched, and never navigates',
    (tester) async {
      final failingDio =
          Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
            ..httpClientAdapter = _FailingAdapter();

      await tester.pumpWidget(_harness(synced, api: failingDio));
      await _openMenu(tester);

      // A push would throw against this harness's `GoRouter`-less
      // `MaterialApp`, so a passing tap is itself evidence no navigation
      // occurred -- but assert the toast explicitly rather than relying on
      // absence of an exception.
      await tester.tap(
        find.widgetWithText(PopupMenuItem<TrailAction>, 'Edit'),
      );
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
    },
  );

  testWidgets(
    'Account B, looking at the overlap row, is offered Remove '
    'and Update but never Delete or Download -- this is the state Phase '
    'was once claimed to be impossible',
    (tester) async {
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
    },
  );

  testWidgets(
    'Control: account A, the owner of the same overlap row\'s '
    'local capture, is offered Delete but never Remove',
    (tester) async {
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
    },
  );

  group('blocking the author', () {
    final bob = Actor.fromJson(
      const TestActor(
        id: 'actor-bob',
        preferredUsername: 'bob',
        domain: 'other.example',
        username: 'Bob',
      ).toJson(),
    );
    final byBob = Trail.empty().copyWith(
      id: 'server-5',
      author: 'actor-bob',
      name: 'Trail by Bob',
      syncState: TrailSyncState.synced,
      lat: 1,
      lon: 1,
      expand: TrailExpand(author: bob),
    );
    final blockedBob = byBob.copyWith(
      viewerBlock: const ViewerBlock(
        id: 'blk000000000001',
        created: '2026-12-01 00:00:01.000Z',
      ),
    );

    /// The entries of the open menu from top to bottom: an action, or
    /// 'divider'.
    List<Object> entries() {
      final all = find.byWidgetPredicate(
        (w) => w is PopupMenuItem<TrailAction> || w is PopupMenuDivider,
      );
      return [
        for (final e in all.evaluate())
          if (e.widget is PopupMenuItem<TrailAction>)
            (e.widget as PopupMenuItem<TrailAction>).value!
          else
            'divider',
      ];
    }

    testWidgets('is offered after the download family, behind a divider', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(byBob));
      await _openMenu(tester);

      expect(entries(), [
        TrailAction.open,
        TrailAction.directions,
        'divider',
        TrailAction.download,
        'divider',
        TrailAction.report,
        TrailAction.block,
      ]);
      expect(find.text('Block user'), findsOneWidget);
    });

    testWidgets('comes before the Delete group', (tester) async {
      await tester.pumpWidget(_harness(byBob, ownLiveCapture: true));
      await _openMenu(tester);

      expect(entries(), [
        TrailAction.open,
        TrailAction.directions,
        'divider',
        TrailAction.report,
        TrailAction.block,
        'divider',
        TrailAction.delete,
      ]);
    });

    testWidgets('says Unblock user for a trail that carries the block', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(blockedBob));
      await _openMenu(tester);

      expect(find.text('Unblock user'), findsOneWidget);
      expect(find.text('Block user'), findsNothing);
      expect(entries().last, TrailAction.unblock);
    });

    testWidgets('does not ask the block set', (tester) async {
      final blocks = _RecordingBlockedUsers({'actor-bob'});
      await tester.pumpWidget(_harness(byBob, blockedUsers: () => blocks));
      await _openMenu(tester);

      expect(find.text('Block user'), findsOneWidget);
      expect(find.text('Unblock user'), findsNothing);
    });

    testWidgets('unblocks by the id of the block the trail carries', (
      tester,
    ) async {
      final blocks = _RecordingBlockedUsers();
      await tester.pumpWidget(_harness(blockedBob, blockedUsers: () => blocks));
      await _openMenu(tester);

      await tester.tap(find.text('Unblock user'));
      await tester.pumpAndSettle();

      expect(blocks.unblocks, [
        (actorId: 'actor-bob', blockId: 'blk000000000001'),
      ]);
      await tester.pump(const Duration(seconds: 5));
    });

    Future<void> blockFromMenu(WidgetTester tester) async {
      await tester.tap(find.text('Block user'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Block user'),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('hands the block it made to the screen', (tester) async {
      final made = <ViewerBlock?>[];
      await tester.pumpWidget(
        _harness(
          byBob,
          blockedUsers: _MakingBlockedUsers.new,
          onBlocked: made.add,
        ),
      );
      await _openMenu(tester);

      await blockFromMenu(tester);

      expect(made, [
        const ViewerBlock(
          id: 'made00000000001',
          created: '2026-12-02 00:00:01.000Z',
        ),
      ]);
    });

    testWidgets('offers Unblock user from the block it made and unblocks by '
        'its id', (tester) async {
      late _MakingBlockedUsers blocks;
      await tester.pumpWidget(
        _harness(
          byBob,
          blockedUsers: () => blocks = _MakingBlockedUsers(),
        ),
      );
      await _openMenu(tester);
      await blockFromMenu(tester);

      await _openMenu(tester);
      expect(find.text('Unblock user'), findsOneWidget);
      expect(find.text('Block user'), findsNothing);

      await tester.tap(find.text('Unblock user'));
      await tester.pumpAndSettle();

      expect(blocks.unblocks, [
        (actorId: 'actor-bob', blockId: 'made00000000001'),
      ]);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('offers Block user again after the unblock', (tester) async {
      await tester.pumpWidget(
        _harness(byBob, blockedUsers: _MakingBlockedUsers.new),
      );
      await _openMenu(tester);
      await blockFromMenu(tester);
      await _openMenu(tester);
      await tester.tap(find.text('Unblock user'));
      await tester.pumpAndSettle();

      await _openMenu(tester);

      expect(find.text('Block user'), findsOneWidget);
      expect(find.text('Unblock user'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('prefers the block the trail carries over the one it made', (
      tester,
    ) async {
      late _MakingBlockedUsers blocks;
      await tester.pumpWidget(
        _harness(
          byBob,
          blockedUsers: () => blocks = _MakingBlockedUsers(),
        ),
      );
      await _openMenu(tester);
      await blockFromMenu(tester);

      await tester.pumpWidget(
        _harness(
          blockedBob,
          blockedUsers: () => blocks = _MakingBlockedUsers(),
        ),
      );
      await _openMenu(tester);
      await tester.tap(find.text('Unblock user'));
      await tester.pumpAndSettle();

      expect(blocks.unblocks.single.blockId, 'blk000000000001');
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('is not offered on the own trail', (tester) async {
      final own = byBob.copyWith(
        author: 'actor-id',
        expand: TrailExpand(
          author: Actor.fromJson(
            const TestActor(
              id: 'actor-id',
              preferredUsername: 'tester',
            ).toJson(),
          ),
        ),
      );
      await tester.pumpWidget(_harness(own));
      await _openMenu(tester);

      expect(find.text('Block user'), findsNothing);
      expect(find.text('Unblock user'), findsNothing);
    });

    testWidgets('is not offered for a recording that is not on the server', (
      tester,
    ) async {
      final recording = byBob.copyWith(
        id: '',
        localId: 'local-3-0',
        syncState: TrailSyncState.pending,
      );
      await tester.pumpWidget(_harness(recording));
      await _openMenu(tester);

      expect(find.text('Block user'), findsNothing);
      expect(find.text('Unblock user'), findsNothing);
    });

    testWidgets('is not offered without the author record', (tester) async {
      await tester.pumpWidget(_harness(byBob.copyWith(expand: null)));
      await _openMenu(tester);

      expect(find.text('Block user'), findsNothing);
    });

    testWidgets('shrinks the menu of the notice to Report trail and Unblock user', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(blockedBob, noticeMenu: true));
      await _openMenu(tester);

      expect(entries(), [TrailAction.report, TrailAction.unblock]);
    });

    for (final blocked in [false, true]) {
      testWidgets(
        'wraps ${blocked ? 'Unblock' : 'Block'} user at 200 percent text',
        (tester) async {
          tester.view.physicalSize = const Size(320, 800);
          tester.view.devicePixelRatio = 1.0;
          tester.platformDispatcher.textScaleFactorTestValue = 2.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

          await tester.pumpWidget(_harness(blocked ? blockedBob : byBob));
          await _openMenu(tester);

          expect(
            find.text(blocked ? 'Unblock user' : 'Block user'),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('offline shows the offline toast and opens nothing', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(byBob, online: false));
      await _openMenu(tester);

      await tester.tap(find.text('Block user'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(TrailDropdown)),
      );
      final toasts = container.read(toastProvider);
      expect(toasts, hasLength(1));
      expect(toasts.single.type, ToastType.warning);
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('reporting the trail', () {
    final bob = Actor.fromJson(
      const TestActor(
        id: 'actor-bob',
        preferredUsername: 'bob',
        domain: 'other.example',
        username: 'Bob',
      ).toJson(),
    );
    final byBob = Trail.empty().copyWith(
      id: 'server-6',
      author: 'actor-bob',
      name: 'Trail by Bob',
      syncState: TrailSyncState.synced,
      lat: 1,
      lon: 1,
      expand: TrailExpand(author: bob),
    );
    final blockedBob = byBob.copyWith(
      viewerBlock: const ViewerBlock(
        id: 'blk000000000001',
        created: '2026-12-01 00:00:01.000Z',
      ),
    );

    List<Object> entries() {
      final all = find.byWidgetPredicate(
        (w) => w is PopupMenuItem<TrailAction> || w is PopupMenuDivider,
      );
      return [
        for (final e in all.evaluate())
          if (e.widget is PopupMenuItem<TrailAction>)
            (e.widget as PopupMenuItem<TrailAction>).value!
          else
            'divider',
      ];
    }

    testWidgets('comes before Block user', (tester) async {
      await tester.pumpWidget(_harness(byBob));
      await _openMenu(tester);

      final labels = [
        for (final tile in tester.widgetList<ListTile>(
          find.descendant(
            of: find.byType(PopupMenuItem<TrailAction>),
            matching: find.byType(ListTile),
          ),
        ))
          (tile.title as Text).data,
      ];
      expect(labels.indexOf('Report trail'), labels.indexOf('Block user') - 1);
      expect(labels.indexOf('Report trail'), isNonNegative);
    });

    testWidgets('stays next to Unblock user while the author is blocked', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(blockedBob));
      await _openMenu(tester);

      final all = entries();
      expect(all[all.length - 2], TrailAction.report);
      expect(all.last, TrailAction.unblock);
    });

    testWidgets('is in the menu of the notice', (tester) async {
      await tester.pumpWidget(_harness(blockedBob, noticeMenu: true));
      await _openMenu(tester);

      expect(find.text('Report trail'), findsOneWidget);
    });

    testWidgets('is not offered on the own trail', (tester) async {
      final own = byBob.copyWith(
        author: 'actor-id',
        expand: TrailExpand(
          author: Actor.fromJson(
            const TestActor(
              id: 'actor-id',
              preferredUsername: 'tester',
            ).toJson(),
          ),
        ),
      );
      await tester.pumpWidget(_harness(own));
      await _openMenu(tester);

      expect(find.text('Report trail'), findsNothing);
    });

    testWidgets('is not offered on a trail without a server id', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(byBob.copyWith(id: '')));
      await _openMenu(tester);

      expect(find.text('Report trail'), findsNothing);
    });

    testWidgets('is not offered without an author record', (tester) async {
      await tester.pumpWidget(_harness(byBob.copyWith(expand: null)));
      await _openMenu(tester);

      expect(find.text('Report trail'), findsNothing);
    });

    testWidgets('opens the form with the trail as its target', (tester) async {
      Object? extra;
      await tester.pumpWidget(_harness(byBob, onReport: (e) => extra = e));
      await _openMenu(tester);

      await tester.tap(find.text('Report trail'));
      await tester.pumpAndSettle();

      expect(find.text('report form'), findsOneWidget);
      expect(extra, isA<ReportTarget>());
      final target = extra as ReportTarget;
      expect(target.kind, ReportKind.trail);
      expect(target.id, 'server-6');
      expect(target.title, 'Trail by Bob');
      expect(target.author.id, 'actor-bob');
    });

    testWidgets('offline shows the offline toast and opens nothing', (
      tester,
    ) async {
      Object? extra;
      await tester.pumpWidget(
        _harness(byBob, online: false, onReport: (e) => extra = e),
      );
      await _openMenu(tester);

      await tester.tap(find.text('Report trail'));
      await tester.pumpAndSettle();

      expect(find.text('report form'), findsNothing);
      expect(extra, isNull);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(TrailDropdown)),
      );
      final toasts = container.read(toastProvider);
      expect(toasts, hasLength(1));
      expect(toasts.single.type, ToastType.warning);
      await tester.pump(const Duration(seconds: 5));
    });
  });
}
