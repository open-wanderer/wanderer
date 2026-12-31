import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/router_provider.dart';
import 'package:wanderer/provider/trail/draft_trails_provider.dart';
import 'package:wanderer/provider/trail/trail_filter_provider.dart';
import 'package:wanderer/provider/trail/trail_library_provider.dart';
import 'package:wanderer/provider/trail/trail_sync_provider.dart';
import 'package:wanderer/routes/library_screen.dart';
import 'package:wanderer/util/trail/offline_filter_bounds.dart';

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
  Set<String> build() => {};
}

class _StubLibrary extends TrailLibraryNotifier {
  _StubLibrary(this._trails);

  final List<Trail> _trails;

  @override
  List<Trail> build() => _trails;
}

/// Hides every trail on the screen that the filter applies to.
class _StubFilter extends TrailFilterNotifier {
  _StubFilter({required this.hideAll});

  final bool hideAll;

  @override
  Future<TrailFilter> build(String filterId) async {
    final filter = buildDefaultTrailFilter(kOfflineTrailFilterValues);
    return hideAll ? filter.copyWith(distanceMin: 1000) : filter;
  }
}

void main() {
  final draft = Trail.empty().copyWith(
    name: 'Morning recording',
    id: '',
    localId: 'local-1-0',
    syncState: TrailSyncState.draft,
  );
  final download = Trail.empty().copyWith(name: 'Lake loop', id: 'server-1');

  Future<GoRouter> pumpScreen(
    WidgetTester tester, {
    required List<Trail> drafts,
    required List<Trail> downloads,
    bool hideAll = false,
  }) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final router = GoRouter(
      initialLocation: '/library',
      routes: [
        GoRoute(
          path: '/library',
          builder: (context, state) => const Scaffold(body: LibraryScreen()),
        ),
        GoRoute(
          path: '/trail/local/:localId',
          builder: (context, state) => const Scaffold(),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          routerProvider.overrideWithValue(router),
          draftTrailsProvider.overrideWithValue(drafts),
          trailLibraryProvider.overrideWith(() => _StubLibrary(downloads)),
          trailFilterProvider('library')
              .overrideWith(() => _StubFilter(hideAll: hideAll)),
          authProvider.overrideWith(_StubAuth.new),
          unitProvider.overrideWithValue('metric'),
          trailSyncProvider.overrideWith(() => _StubTrailSync()),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return router;
  }

  testWidgets('drafts are listed above the downloads and open locally', (
    tester,
  ) async {
    final router = await pumpScreen(
      tester,
      drafts: [draft],
      downloads: [download],
    );

    expect(find.text('Drafts (1)'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Morning recording')).dy,
      lessThan(tester.getTopLeft(find.text('Downloaded')).dy),
    );
    expect(find.text('Lake loop'), findsOneWidget);

    await tester.tap(find.text('Morning recording'));
    await tester.pumpAndSettle();
    expect(router.state.uri.toString(), '/trail/local/local-1-0');
  });

  testWidgets('a filter hides downloads but never drafts', (tester) async {
    await pumpScreen(
      tester,
      drafts: [draft],
      downloads: [download],
      hideAll: true,
    );

    expect(find.text('Morning recording'), findsOneWidget);
    expect(find.text('Lake loop'), findsNothing);
    expect(find.text('No trails found'), findsOneWidget);
  });

  testWidgets('the search narrows drafts too', (tester) async {
    await pumpScreen(tester, drafts: [draft], downloads: [download]);

    await tester.enterText(find.byType(TextField).first, 'lake');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(find.text('Morning recording'), findsNothing);
    expect(find.text('Drafts (1)'), findsNothing);
    expect(find.text('Lake loop'), findsOneWidget);
  });

  testWidgets('no headings without drafts', (tester) async {
    await pumpScreen(tester, drafts: [], downloads: [download]);
    expect(find.text('Downloaded'), findsNothing);
    expect(find.textContaining('Drafts'), findsNothing);
  });

  testWidgets('only drafts: no downloads heading and no empty state', (
    tester,
  ) async {
    await pumpScreen(tester, drafts: [draft], downloads: []);
    expect(find.text('Morning recording'), findsOneWidget);
    expect(find.text('Downloaded'), findsNothing);
    expect(find.text('No downloaded trails'), findsNothing);
  });
}
