// Widget test, deliberately not a source-grep test. An unsynced trail's
// DETAIL screen once showed the generic cache-provenance-gated "Offline"
// badge instead of its upload state. That badge no longer exists at all --
// it was deleted and the surviving green pill re-gated onto library
// membership; Cases D/D2 below pin that membership-derived behaviour.
//
// This suite's fixtures deliberately cover the membership axis (Cases
// D/D2/E vary `availableOffline` and library membership while holding
// `syncState: synced`) -- they do NOT construct the overlap state
// (`availableOffline: true` paired with a non-synced `syncState`, the shape
// `TrailDownloadService.downloadTrail`'s carry-forward produces). Unsynced-
// ness and library membership are independent axes, and a row can be both;
// the overlap fixture lives in `trail_dropdown_menu_test.dart`.
//
// Why `TrailPanel` IS mountable here, with a `Trail.empty().copyWith(...)`
// fixture that carries `expand: null`:
// - `expand: null` => `trail.expand?.gpx == null` => the `TrailMap` /
//   `ElevationProfile` block (`trail_panel.dart`) is skipped entirely, so no
//   native `maplibre` platform view (the panel's own `onlineStatusProvider`
//   watch lives inside that same block; the section's is stubbed below).
// - `expand: null` => no `TrailExpand.author` => no `ActorAvatar`;
//   `waypointsViaTrail ?? []` is empty => `TrailTimeline` early-returns
//   `SizedBox.shrink()` before it reads anything.
// - `photos`/`localPhotos` empty => no `PhotoCollage`.
// - `description: ''` => the `no_description_for_now` `Text` branch, not
//   `flutter_html`.
// - `category: null` => no `TrailCategoryLabel`.
// - For the unsynced fixtures `showsServerTabs` is `false` (the
//   `!isUnsyncedState(...)`), so there is no `TabBar` and `_TabContent` holds
//   only the About tab. For the synced fixtures it is `true`, so
//   `SummitLogList` and `CommentList` are CONSTRUCTED (both are `const`-
//   constructor `ConsumerWidget`s) but `_TabContentState.build` returns only
//   `children[_index]` (0 = About), so neither is ever built and
//   `summitLogListProvider`/`commentProvider` are never read.
//
// Four provider overrides, and what each stands in for:
// - `authProvider` -- `TrailPanel` opens with
//   `ref.watch(authProvider).requireValue!`. `requireValue` THROWS on
//   `AsyncLoading`, so `_StubAuth` overrides `build()` SYNCHRONOUSLY
//   (`UserEntity? build() => ...`, a legal covariant override of the
//   generated `FutureOr<UserEntity?> build()`), publishing `AsyncData`
//   immediately instead of the one-frame-loading async shape
//   `trail_dropdown_menu_test.dart`'s `_StubAuth` uses.
// - `unitProvider` -- a plain `$Provider<String>` with a generated
//   `overrideWithValue`; without it `settingsProvider` -> ObjectBox is
//   reached.
// - `trailSyncProvider` -- `_StubTrailSync`, copied from
//   `sync_status_chip_test.dart`, with a caller-supplied in-flight `Set` and
//   an `onRetry` recorder.
// - `onlineStatusProvider` -- `_StubOnline`. The panel watches it only inside
//   the map block (skipped here), but `SyncStatusSection` watches it to decide
//   between "Upload now" and the offline copy, so the harness stubs it.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/components/trail/stat_chip.dart';
import 'package:wanderer/components/trail/sync_status_chip.dart';
import 'package:wanderer/components/trail/sync_status_section.dart';
import 'package:wanderer/components/trail/trail_panel.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/trail/trail_sync_provider.dart';

/// Copied from `trail_dropdown_menu_test.dart`'s fixture fields, but with a
/// SYNCHRONOUS `build()` -- see this file's header comment for why.
class _StubAuth extends Auth {
  @override
  UserEntity? build() => UserEntity(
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

/// Copied from `sync_status_chip_test.dart` -- caller-controlled in-flight
/// set, and a `retry` recorder instead of touching ObjectBox/the API.
class _StubTrailSync extends TrailSync {
  _StubTrailSync(this._initial, {this.onRetry});

  final Set<String> _initial;
  final void Function(String localId)? onRetry;

  @override
  Set<String> build() => _initial;

  @override
  Future<void> retry(String localId) async {
    onRetry?.call(localId);
  }
}

class _StubOnline extends OnlineStatus {
  @override
  bool build() => true;
}

Widget _harness(
  Trail trail, {
  required ScrollController scrollController,
  bool availableOffline = false,
  PreferredSizeWidget? appBar,
  Set<String> inFlight = const {},
  void Function(String)? onRetry,
}) {
  return ProviderScope(
    overrides: [
      authProvider.overrideWith(_StubAuth.new),
      unitProvider.overrideWithValue('metric'),
      onlineStatusProvider.overrideWith(_StubOnline.new),
      trailSyncProvider.overrideWith(
        () => _StubTrailSync(inFlight, onRetry: onRetry),
      ),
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
        extendBodyBehindAppBar: appBar != null,
        appBar: appBar,
        body: TrailPanel(
          trail: trail,
          scrollController: scrollController,
          availableOffline: availableOffline,
        ),
      ),
    ),
  );
}

/// Exactly one section, no title chip, and the section sits BELOW the stat
/// chips (its top edge is at or past the bottom of the first StatChip).
void _expectSectionBelowStats(WidgetTester tester) {
  expect(find.byType(SyncStatusSection), findsOneWidget);
  expect(
    find.byType(SyncStatusChip),
    findsNothing,
    reason: 'The detail screen shows the section, not the title chip.',
  );
  final statBottom = tester.getBottomLeft(find.byType(StatChip).first).dy;
  final sectionTop = tester.getTopLeft(find.byType(SyncStatusSection)).dy;
  expect(sectionTop, greaterThanOrEqualTo(statBottom));
}

void main() {
  final baseFixture = Trail.empty().copyWith(
    expand: null,
    photos: const [],
    localPhotos: const [],
    description: '',
    category: null,
  );

  testWidgets(
    'Case A -- unsynced, pending: shows Waiting to upload in exactly one '
    'SyncStatusSection below the stat chips, no SyncStatusChip, and no '
    'Offline text',
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);

      final trail = baseFixture.copyWith(
        id: '',
        localId: 'local-1-0',
        isLocal: true,
        syncState: TrailSyncState.pending,
      );

      await tester.pumpWidget(_harness(trail, scrollController: controller));
      await tester.pumpAndSettle();

      expect(find.text('Waiting to upload'), findsOneWidget);
      _expectSectionBelowStats(tester);
      expect(find.text('Offline'), findsNothing);
    },
  );

  testWidgets(
    'Case B -- unsynced, in-flight: shows Uploading… and a spinner',
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);

      final trail = baseFixture.copyWith(
        id: '',
        localId: 'local-1-0',
        isLocal: true,
        syncState: TrailSyncState.pending,
      );

      await tester.pumpWidget(
        _harness(
          trail,
          scrollController: controller,
          inFlight: {'local-1-0'},
        ),
      );
      // The indeterminate spinner animates forever -- pump a single frame
      // rather than pumpAndSettle, which would time out waiting for it to
      // stop (same reasoning as sync_status_chip_test.dart).
      await tester.pump();

      expect(find.text('Uploading…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      _expectSectionBelowStats(tester);
    },
  );

  testWidgets(
    'Case C -- unsynced, failed: shows Upload failed, and tapping the '
    "section's Retry calls TrailSync.retry with the local id",
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);

      final trail = baseFixture.copyWith(
        id: '',
        localId: 'local-1-0',
        isLocal: true,
        syncState: TrailSyncState.failed,
      );

      String? retried;
      await tester.pumpWidget(
        _harness(
          trail,
          scrollController: controller,
          onRetry: (id) => retried = id,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Upload failed'), findsOneWidget);
      _expectSectionBelowStats(tester);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Retry'));
      await tester.pumpAndSettle();

      expect(retried, 'local-1-0');
    },
  );

  testWidgets(
    'Case C2 -- unsynced, draft: shows Not uploaded yet with Upload and '
    'Discard, in the section below the stat chips',
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);

      final trail = baseFixture.copyWith(
        id: '',
        localId: 'local-1-0',
        isLocal: true,
        syncState: TrailSyncState.draft,
      );

      await tester.pumpWidget(_harness(trail, scrollController: controller));
      await tester.pumpAndSettle();

      expect(find.text('Not uploaded yet'), findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'Upload'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Discard'), findsOneWidget);
      _expectSectionBelowStats(tester);
    },
  );

  testWidgets(
    'Case D control -- downloaded trail (cached AND library member): shows '
    'Available offline, renders NO SyncStatusChip and NO SyncStatusSection '
    'at all, and renders none of the sync strings',
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);

      final trail = baseFixture.copyWith(
        id: 'server-1',
        isLocal: true,
        syncState: TrailSyncState.synced,
      );

      await tester.pumpWidget(
        _harness(trail, scrollController: controller, availableOffline: true),
      );
      await tester.pumpAndSettle();

      // The badge follows library membership, not the
      // cache-provenance flag -- the grey "Offline" pill no longer exists
      // at all.
      expect(find.text('Available offline'), findsOneWidget);
      expect(find.text('Offline'), findsNothing);
      // Load-bearing: the fix gates the chip's construction on
      // isUnsyncedState, so for a synced trail the widget is never built --
      // not merely built-and-self-suppressed. findsNothing proves the
      // stronger guarantee this suite demands.
      expect(find.byType(SyncStatusChip), findsNothing);
      expect(find.byType(SyncStatusSection), findsNothing);
      expect(find.text('Waiting to upload'), findsNothing);
      expect(find.text('Uploading…'), findsNothing);
      expect(find.text('Upload failed · Tap to retry'), findsNothing);
    },
  );

  testWidgets(
    'Case D2 -- cached-looking trail NOT in this account\'s library: '
    'renders no stored-on-device badge at all',
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);

      // The invariant this pins: the badge follows library membership, not
      // cache provenance, so a timed-out fetch that leaves a downloaded-
      // looking cached model on screen cannot conjure a badge this account
      // has no claim to.
      final trail = baseFixture.copyWith(
        id: 'server-1',
        isLocal: true,
        syncState: TrailSyncState.synced,
      );

      await tester.pumpWidget(
        _harness(
          trail,
          scrollController: controller,
          availableOffline: false,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Available offline'), findsNothing);
      expect(find.text('Offline'), findsNothing);
      expect(find.byType(SyncStatusSection), findsNothing);
      expect(find.byType(SyncStatusChip), findsNothing);
    },
  );

  testWidgets(
    'Case E control -- remote trail: shows Available offline, no Offline '
    'text, and neither a SyncStatusChip nor a SyncStatusSection',
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);

      final trail = baseFixture.copyWith(
        id: 'server-2',
        isLocal: false,
        syncState: TrailSyncState.synced,
      );

      await tester.pumpWidget(
        _harness(trail, scrollController: controller, availableOffline: true),
      );
      await tester.pumpAndSettle();

      expect(find.text('Available offline'), findsOneWidget);
      expect(find.text('Offline'), findsNothing);
      expect(find.byType(SyncStatusChip), findsNothing);
      expect(find.byType(SyncStatusSection), findsNothing);
    },
  );

  test(
    'source gate: the panel renders the section, the cards keep the chip',
    () {
      expect(
        Directory('lib').existsSync(),
        isTrue,
        reason: 'Run with the working directory set to "app/".',
      );
      String code(String path) => File(path)
          .readAsStringSync()
          .split('\n')
          .where((l) => !RegExp(r'^\s*//').hasMatch(l))
          .join('\n');

      final panel = code('lib/components/trail/trail_panel.dart');
      expect(panel.contains('SyncStatusSection(trail: trail)'), isTrue);
      expect(
        panel.contains('SyncStatusChip('),
        isFalse,
        reason: 'The detail screen uses the section; the chip is for lists.',
      );
      expect(
        code(
          'lib/components/trail/trail_card.dart',
        ).contains('SyncStatusChip(trail: trail)'),
        isTrue,
      );
      expect(
        code(
          'lib/components/trail/trail_list_item.dart',
        ).contains('SyncStatusChip(trail: trail)'),
        isTrue,
      );
    },
  );

  testWidgets('an empty paragraph as description shows the placeholder', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _harness(
        baseFixture.copyWith(
          id: '',
          localId: 'local-1-0',
          isLocal: true,
          syncState: TrailSyncState.pending,
          description: '<p></p>',
        ),
        scrollController: controller,
      ),
    );
    await tester.pumpAndSettle();

    final l10n = AppLocalizations.of(tester.element(find.byType(TrailPanel)))!;
    expect(find.text(l10n.no_description_for_now), findsOneWidget);
  });

  testWidgets('a trail without a photo starts below the app bar', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(402, 874);
    tester.view.padding = const FakeViewPadding(top: 59);
    addTearDown(tester.view.reset);
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _harness(
        baseFixture.copyWith(name: 'Lake', date: DateTime(2026, 8, 8)),
        scrollController: controller,
        appBar: AppBar(),
      ),
    );
    await tester.pump();

    final appBar = tester.getRect(find.byType(AppBar));
    expect(appBar.bottom, 59 + kToolbarHeight);
    expect(
      tester.getRect(find.text('August 8, 2026')).top,
      greaterThanOrEqualTo(appBar.bottom),
    );
  });
}
