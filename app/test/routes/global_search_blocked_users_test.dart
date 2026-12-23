// Mounts the real search screen with the real search and block set. The HTTP
// adapter, the signed-in user and the history store are replaced.

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/components/base/wanderer_no_results.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/category.dart';
import 'package:wanderer/models/global_search_models.dart';
import 'package:wanderer/models/search_history_item.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/moderation/blocked_users_provider.dart';
import 'package:wanderer/provider/search/search_history_provider.dart';
import 'package:wanderer/provider/trail/category_provider.dart';
import 'package:wanderer/provider/trail/subcategory_provider.dart';
import 'package:wanderer/routes/global_search_screen.dart';

import '../provider/moderation/moderation_test_server.dart';

class _StubAuth extends Auth {
  @override
  Future<UserEntity?> build() async => UserEntity(
    id: 'user-me',
    collectionId: 'users',
    collectionName: 'users',
    actorId: 'actor-me',
    username: 'tester',
    preferredUsername: 'tester',
    email: 'tester@example.com',
    iri: 'https://example.test/u/tester',
    serverUrl: 'https://example.test',
    created: DateTime(2024),
    updated: DateTime(2024),
  );
}

class _StubApi extends Api {
  _StubApi(this._dio);

  final Dio _dio;

  @override
  Dio build() => _dio;
}

class _EmptyCategories extends CategoryNotifier {
  @override
  Future<List<Category>> build() async => const [];
}

/// The history store, kept in memory.
class _MemoryHistory extends SearchHistoryNotifier {
  _MemoryHistory(this._items);

  final List<SearchHistoryItem> _items;

  @override
  List<SearchHistoryItem> build() => List.of(_items);

  @override
  void record(SearchHistoryItem item) {
    state = [item, ...state.where((i) => i.key != item.key)];
  }

  @override
  void remove(Iterable<SearchHistoryItem> items) {
    final keys = {for (final i in items) i.key};
    state = [
      for (final i in state)
        if (!keys.contains(i.key)) i,
    ];
  }
}

const _bob = TestActor(
  id: 'actor-bob',
  preferredUsername: 'bob',
  username: 'Bob Remote',
  domain: 'other.example',
);
const _eve = TestActor(
  id: 'actor-eve',
  preferredUsername: 'eve',
  username: 'Eve Local',
);

void main() {
  late ModerationTestServer server;

  setUp(() {
    server = ModerationTestServer()
      ..addActor(_bob)
      ..addActor(_eve)
      ..trails.addAll(const [
        TestTrail('trail_of_bob', 'actor-bob'),
        TestTrail('trail_of_eve', 'actor-eve'),
      ])
      ..lists.addAll(const [
        TestList('list_of_bob', 'actor-bob'),
        TestList('list_of_eve', 'actor-eve'),
      ])
      ..searchableActorIds.addAll(['actor-bob', 'actor-eve']);
  });

  Future<ProviderContainer> pumpSearch(
    WidgetTester tester, {
    List<SearchHistoryItem> history = const [],
  }) async {
    tester.view.physicalSize = const Size(1080, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
      ..httpClientAdapter = server;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiProvider.overrideWith(() => _StubApi(dio)),
          authProvider.overrideWith(_StubAuth.new),
          unitProvider.overrideWithValue('metric'),
          categoryProvider.overrideWith(_EmptyCategories.new),
          subcategoryProvider.overrideWithValue(const []),
          searchHistoryProvider.overrideWith(() => _MemoryHistory(history)),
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
          home: const GlobalSearchScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(Scaffold)));
  }

  Future<void> search(WidgetTester tester, String query) async {
    await tester.enterText(find.byType(TextField), query);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
  }

  int searchRequests() => server.requests
      .where(
        (r) => r.path.startsWith('/search/') || r.path.startsWith('/geocoding'),
      )
      .length;

  // The request is answered while the tester pumps; awaiting it first would
  // never finish in the test's fake time.
  Future<void> block(
    WidgetTester tester,
    ProviderContainer container,
    TestActor actor,
  ) async {
    final outcome = container
        .read(blockedUsersProvider.notifier)
        .block(actor.toActor(), forAccount: 'user-me');
    await tester.pumpAndSettle();
    expect((await outcome).outcome, BlockOutcome.done);
  }

  Future<void> unblock(
    WidgetTester tester,
    ProviderContainer container,
    TestActor actor,
  ) async {
    final outcome = container
        .read(blockedUsersProvider.notifier)
        .unblock(actor.id, forAccount: 'user-me');
    await tester.pumpAndSettle();
    expect(await outcome, BlockOutcome.done);
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  testWidgets('a block removes that author from the results at once', (
    tester,
  ) async {
    final container = await pumpSearch(tester);
    await search(tester, 'ridge');

    expect(find.text('trail_of_bob'), findsOneWidget);
    expect(find.text('trail_of_eve'), findsOneWidget);
    expect(find.text('list_of_bob'), findsOneWidget);
    expect(find.text('Bob Remote'), findsOneWidget);
    final requestsBefore = searchRequests();

    await block(tester, container, _bob);

    expect(find.text('trail_of_bob'), findsNothing);
    expect(find.text('list_of_bob'), findsNothing);
    expect(find.text('Bob Remote'), findsNothing);
    expect(find.text('trail_of_eve'), findsOneWidget);
    expect(find.text('list_of_eve'), findsOneWidget);
    expect(find.text('Eve Local'), findsOneWidget);
    expect(searchRequests(), requestsBefore);
    await unmount(tester);
  });

  testWidgets('results of two blocked authors give the no results view', (
    tester,
  ) async {
    final container = await pumpSearch(tester);
    await search(tester, 'ridge');

    await block(tester, container, _bob);
    await block(tester, container, _eve);

    expect(find.byType(WandererNoResults), findsOneWidget);
    expect(find.text('trail_of_eve'), findsNothing);
    await unmount(tester);
  });

  testWidgets('the history leaves out blocked users and keeps their entries', (
    tester,
  ) async {
    final trailOfBob = TrailHistoryItem(
      TrailSearchResult.fromJson(server.trails[0].toSearchHit()),
    );
    final trailOfEve = TrailHistoryItem(
      TrailSearchResult.fromJson(server.trails[1].toSearchHit()),
    );
    final listOfBob = ListHistoryItem(
      ListSearchResult.fromJson(server.lists[0].toSearchHit()),
    );
    final actorBob = ActorHistoryItem(
      ActorSearchResult(
        id: 'actor-bob',
        username: 'Bob Remote',
        preferredUsername: 'bob',
        domain: 'other.example',
        iri: 'https://other.example/u/bob',
      ),
    );
    const place = LocationHistoryItem(
      LocationSearchResult(
        name: 'Zugspitze',
        description: 'Bayern',
        lat: 47.4,
        lon: 10.9,
        category: 'natural',
        type: 'peak',
      ),
    );
    final container = await pumpSearch(
      tester,
      history: [trailOfBob, place, trailOfEve, listOfBob, actorBob],
    );
    expect(find.text('trail_of_bob'), findsOneWidget);

    await block(tester, container, _bob);

    expect(find.text('trail_of_bob'), findsNothing);
    expect(find.text('list_of_bob'), findsNothing);
    expect(find.text('Bob Remote'), findsNothing);
    expect(find.text('trail_of_eve'), findsOneWidget);
    expect(find.text('Zugspitze'), findsOneWidget);
    expect(container.read(searchHistoryProvider), hasLength(5));

    await unblock(tester, container, _bob);

    expect(find.text('trail_of_bob'), findsOneWidget);
    expect(find.text('list_of_bob'), findsOneWidget);
    expect(find.text('Bob Remote'), findsOneWidget);
    await unmount(tester);
  });
}
