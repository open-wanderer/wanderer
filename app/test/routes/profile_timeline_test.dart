import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/components/base/actor_avatar.dart';
import 'package:wanderer/components/profile/timeline_post.dart';
import 'package:wanderer/components/profile/timeline_spine.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/models/category.dart';
import 'package:wanderer/models/feed_item.dart';
import 'package:wanderer/models/follow.dart';
import 'package:wanderer/models/list.dart';
import 'package:wanderer/models/summit_log.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/profile/follow_provider.dart';
import 'package:wanderer/provider/profile/profile_counts_provider.dart';
import 'package:wanderer/provider/profile/profile_feed_provider.dart';
import 'package:wanderer/provider/profile/profile_provider.dart';
import 'package:wanderer/routes/profile_screen.dart';
import 'package:wanderer/theme/theme.dart';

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

class _Online extends OnlineStatus {
  @override
  bool build() => true;
}

Actor _actor(String username, {required String domain, bool isLocal = true}) =>
    Actor(
      id: 'actor-$username',
      collectionId: 'activitypub_actors',
      collectionName: 'activitypub_actors',
      created: DateTime(2025, 5),
      updated: DateTime(2025, 5),
      username: username,
      preferredUsername: username,
      domain: domain,
      summary: '<p>Weekend hiker, mostly in the Alps.</p>',
      followerCount: 42,
      followingCount: 27,
      isLocal: isLocal,
      iri: 'https://$domain/u/$username',
      inbox: 'https://$domain/u/$username/inbox',
      publicKey: 'key',
      lastFetched: '2024-01-01 00:00:00.000Z',
      user: '',
    );

class _StubProfile extends ProfileNotifier {
  _StubProfile(this._result);
  final Actor _result;

  @override
  Future<Actor> build(String handle) async => _result;
}

class _StubFeed extends ProfileFeedNotifier {
  _StubFeed(this._first, this._next);
  final ProfileFeedState _first;
  final Future<ProfileFeedState> Function(ProfileFeedState current)? _next;

  @override
  Future<ProfileFeedState> build(String handle) async => _first;

  @override
  Future<ProfileFeedState> appendPage(ProfileFeedState current, int nextPage) =>
      _next!(current);
}

class _StubFollow extends FollowNotifier {
  @override
  FutureOr<FollowState> build(String profileActorId) =>
      const FollowState(isFollowing: false);
}

Trail _trail(String id, String name, {Actor? author, List<String>? photos}) =>
    Trail(
      id: id,
      name: name,
      location: 'Garmisch',
      distance: 12400,
      elevationGain: 860,
      duration: 16500,
      photos: photos ?? const [],
      created: DateTime(2024),
      updated: DateTime(2024),
      expand: TrailExpand(
        author: author,
        category: const Category(id: 'c', name: 'Hiking'),
      ),
    );

String _ago(int days) => DateTime.now()
    .subtract(Duration(days: days, minutes: 1))
    .toUtc()
    .toIso8601String();

List<FeedItem> _posts(Actor owner, {Actor? logTrailAuthor}) => [
  FeedItem.trail(
    id: 'trail1',
    actor: owner.id,
    type: 'trail',
    created: _ago(0),
    trail: _trail('t1', 'Sunrise ridge loop', author: owner),
  ),
  FeedItem.summitLog(
    id: 'log1',
    actor: owner.id,
    type: 'summit_log',
    created: _ago(1),
    log: SummitLog(
      id: 'l1',
      date: '2026-01-02 00:00:00.000Z',
      collectionId: 'summit_logs',
      collectionName: 'summit_logs',
      text: '<p>Clear all the way up.</p>',
      distance: 14100,
      elevationGain: 1280,
      created: DateTime(2026),
      updated: DateTime(2026),
      expand: SummitLogExpand(
        trail: _trail('t2', 'Kramerspitz', author: logTrailAuthor ?? owner),
      ),
    ),
  ),
  FeedItem.list(
    id: 'list1',
    actor: owner.id,
    type: 'list',
    created: _ago(3),
    list: WandererList(
      id: 'w1',
      name: 'Winter favourites',
      description: '<p>Walkable after <b>snowfall</b>.</p>',
      trails: const ['p1', 'p2', 'p3'],
      expand: ListExpand(author: owner),
    ),
    previewTrails: [
      ListPreviewTrail(
        id: 'p1',
        name: 'Lake path',
        distance: 7200,
        elevationGain: 90,
        authorUsername: owner.preferredUsername,
        authorDomain: owner.domain,
      ),
    ],
  ),
];

ProfileFeedState _state(List<FeedItem> items, {int totalPages = 1}) =>
    ProfileFeedState(
      items: items,
      page: 1,
      perPage: 10,
      totalPages: totalPages,
      totalItems: items.length,
    );

void main() {
  final alice = _actor('alice', domain: 'example.com');
  final remote = _actor('mara', domain: 'other.test', isLocal: false);

  Future<GoRouter> pump(
    WidgetTester tester, {
    required Actor actor,
    required ProfileFeedState feed,
    Future<ProfileFeedState> Function(ProfileFeedState current)? next,
    Size size = const Size(390, 3000),
    double textScale = 1,
    Brightness brightness = Brightness.light,
    Locale locale = const Locale('en'),
  }) async {
    debugAvatarImageProviderFactory = NetworkImage.new;
    addTearDown(() => debugAvatarImageProviderFactory = null);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Widget page(GoRouterState state) => const Scaffold(body: Text('opened'));
    final router = GoRouter(
      initialLocation: '/profile/@p',
      routes: [
        GoRoute(
          path: '/profile/:handle',
          builder: (_, state) =>
              ProfileScreen(handle: state.pathParameters['handle']),
          routes: [
            GoRoute(path: 'trails', builder: (_, state) => page(state)),
            GoRoute(path: 'lists', builder: (_, state) => page(state)),
          ],
        ),
        GoRoute(path: '/trail/:id', builder: (_, state) => page(state)),
        GoRoute(path: '/list/:id', builder: (_, state) => page(state)),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_StubAuth.new),
          unitProvider.overrideWithValue('metric'),
          onlineStatusProvider.overrideWith(_Online.new),
          profileProvider('@p').overrideWith(() => _StubProfile(actor)),
          profileFeedProvider('@p').overrideWith(() => _StubFeed(feed, next)),
          profileCountsProvider(
            actor.id,
            remoteHandle: actor.isLocal ? null : '@mara@other.test',
          ).overrideWith(
            (ref) async => const ProfileCounts(trailCount: 96, listCount: 8),
          ),
          followProvider(actor.id).overrideWith(_StubFollow.new),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          theme: AppTheme.createTheme(brightness),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          locale: locale,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return router;
  }

  Uri location(GoRouter router) => router.state.uri;

  testWidgets('shows trails, summit logs and lists below their days', (
    tester,
  ) async {
    await pump(tester, actor: alice, feed: _state(_posts(alice)));

    expect(find.byType(TimelineDayRow), findsNWidgets(3));
    expect(find.text('Sunrise ridge loop'), findsOneWidget);
    expect(find.text('Garmisch · Hiking'), findsOneWidget);
    expect(find.text('Kramerspitz'), findsOneWidget);
    expect(find.text('Jan 2, 2026 · 14.10 km · 1280 m'), findsOneWidget);
    expect(find.text('Clear all the way up.'), findsOneWidget);
    expect(find.text('Winter favourites'), findsOneWidget);
    expect(find.text('Walkable after snowfall.'), findsOneWidget);
    expect(find.text('Lake path'), findsOneWidget);
    expect(find.text('2 more'), findsOneWidget);
    expect(find.text("You're all caught up."), findsOneWidget);
  });

  testWidgets('posts of a local profile open by id', (tester) async {
    final router = await pump(
      tester,
      actor: alice,
      feed: _state(_posts(alice)),
    );
    for (final (text, target) in [
      ('Sunrise ridge loop', '/trail/t1'),
      ('Kramerspitz', '/trail/t2'),
      ('Winter favourites', '/list/w1'),
      ('Lake path', '/trail/p1'),
      ('2 more', '/list/w1'),
    ]) {
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
      expect(location(router).toString(), target);
      router.pop();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('posts of a remote profile open with their author', (
    tester,
  ) async {
    final other = _actor('ben', domain: 'third.test', isLocal: false);
    final router = await pump(
      tester,
      actor: remote,
      feed: _state(_posts(remote, logTrailAuthor: other)),
    );
    for (final (text, path, handle) in [
      ('Sunrise ridge loop', '/trail/t1', '@mara@other.test'),
      ('Kramerspitz', '/trail/t2', '@ben@third.test'),
      ('Winter favourites', '/list/w1', '@mara@other.test'),
      ('Lake path', '/trail/p1', '@mara@other.test'),
    ]) {
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
      expect(location(router).path, path);
      expect(location(router).queryParameters['handle'], handle);
      router.pop();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('the trail and list counts open their screens', (tester) async {
    final router = await pump(
      tester,
      actor: alice,
      feed: _state(_posts(alice)),
    );
    for (final (count, path) in [('96', 'trails'), ('8', 'lists')]) {
      await tester.tap(find.text(count));
      await tester.pumpAndSettle();
      expect(location(router).path, '/profile/@p/$path');
      router.pop();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('a page too short to scroll loads the next one', (tester) async {
    await pump(
      tester,
      actor: alice,
      feed: _state([_posts(alice).first], totalPages: 2),
      next: (current) async => current.copyWith(items: _posts(alice), page: 2),
    );
    expect(find.text('Winter favourites'), findsOneWidget);
    expect(find.text("You're all caught up."), findsOneWidget);
  });

  testWidgets('a failed page offers a retry and is not asked for again', (
    tester,
  ) async {
    var requests = 0;
    await pump(
      tester,
      actor: alice,
      feed: _state([_posts(alice).first], totalPages: 2),
      next: (current) async => ++requests == 1
          ? current.copyWith(loadMoreFailed: true)
          : current.copyWith(
              items: _posts(alice),
              page: 2,
              loadMoreFailed: false,
            ),
    );
    expect(requests, 1);
    expect(find.text('Sunrise ridge loop'), findsOneWidget);
    expect(find.text('More posts could not be loaded.'), findsOneWidget);

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(requests, 2);
    expect(find.text('More posts could not be loaded.'), findsNothing);
    expect(find.text('Winter favourites'), findsOneWidget);
  });

  testWidgets('builds only the posts near the screen', (tester) async {
    await pump(
      tester,
      actor: alice,
      size: const Size(390, 800),
      feed: _state([
        for (var i = 0; i < 50; i++)
          (_posts(alice).first as FeedItemTrail).copyWith(id: 'trail$i'),
      ]),
    );
    expect(find.byType(TimelinePostRow).evaluate().length, lessThan(12));
  });

  for (final locale in const [Locale('en'), Locale('de')]) {
    testWidgets(
      'fits a narrow screen at a large text size (${locale.languageCode})',
      (tester) async {
        await pump(
          tester,
          actor: alice,
          feed: _state(_posts(alice)),
          size: const Size(320, 6000),
          textScale: 2,
          locale: locale,
        );
        expect(tester.takeException(), isNull);
        expect(find.text('Winter favourites'), findsOneWidget);
      },
    );
  }

  /// The header's avatar; the posts repeat a smaller one.
  Finder headerAvatar() => find.byWidgetPredicate(
    (widget) => widget is ActorAvatar && widget.radius == 32,
  );

  Future<void> scrollTo(WidgetTester tester, double offset) async {
    tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!
        .jumpTo(offset);
    await tester.pump();
  }

  testWidgets('the identity moves into the app bar while scrolling', (
    tester,
  ) async {
    await pump(
      tester,
      actor: alice,
      size: const Size(390, 500),
      feed: _state(_posts(alice)),
    );
    final name = find.text(alice.username).first;
    final handle = find.textContaining('@${alice.username}@');

    expect(tester.getRect(headerAvatar()).width, 64);
    expect(tester.getRect(headerAvatar()).top, greaterThanOrEqualTo(56));
    final nameWidth = tester.getRect(name).width;

    // Halfway, everything is between both ends.
    await scrollTo(tester, 36);
    final midway = tester.getRect(headerAvatar());
    expect(midway.width, inExclusiveRange(32, 64));
    expect(tester.getRect(name).width, lessThan(nameWidth));

    await scrollTo(tester, 200);
    final bar = Rect.fromLTWH(0, 0, 390, 56);
    final avatar = tester.getRect(headerAvatar());
    expect(avatar.width, closeTo(32, 0.01));
    expect(avatar.center.dy, closeTo(28, 0.01));
    for (final text in [name, handle]) {
      final rect = tester.getRect(text);
      expect(rect.top, greaterThanOrEqualTo(bar.top));
      expect(rect.bottom, lessThanOrEqualTo(bar.bottom));
      expect(rect.left, greaterThan(avatar.right));
    }
    expect(
      tester.getRect(name).bottom,
      lessThanOrEqualTo(tester.getRect(handle).top + 0.01),
    );

    await scrollTo(tester, 0);
    expect(tester.getRect(headerAvatar()).width, 64);
    expect(tester.getRect(name).width, nameWidth);
  });

  for (final textScale in const [1.0, 2.0]) {
    testWidgets(
      'a long identity is shortened in the app bar at ${textScale}x',
      (tester) async {
        final long = _actor(
          'an.unusually.long.username.for.a.hiker',
          domain: 'trails.and.summits.example.com',
        );
        await pump(
          tester,
          actor: long,
          size: const Size(320, 700),
          textScale: textScale,
          feed: _state(_posts(long)),
        );
        expect(tester.takeException(), isNull);
        for (final offset in const [40.0, 120.0, 1500.0]) {
          await scrollTo(tester, offset);
          expect(tester.takeException(), isNull);
        }
        final shortened = find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              widget.data == '@${long.username}@${long.domain}' &&
              widget.maxLines == 1,
        );
        final rect = tester.getRect(shortened);
        expect(rect.bottom, lessThanOrEqualTo(56));
        expect(rect.right, lessThanOrEqualTo(320));
      },
    );
  }
}
