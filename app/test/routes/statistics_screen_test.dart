import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/components/base/trail_collection_map.dart';
import 'package:wanderer/components/base/wanderer_offline_state.dart';
import 'package:wanderer/components/base/wanderer_photo.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/category.dart';
import 'package:wanderer/models/feed_item.dart';
import 'package:wanderer/models/settings.dart';
import 'package:wanderer/models/statistics_activity.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/map_style_json_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/profile/statistics_provider.dart';
import 'package:wanderer/provider/settings_provider.dart';
import 'package:wanderer/provider/trail/category_provider.dart';
import 'package:wanderer/provider/trail/trail_filter_provider.dart';
import 'package:wanderer/routes/statistics_screen.dart';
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

class _NoSettings extends SettingsNotifier {
  @override
  Settings? build() => null;
}

class _StubFilter extends TrailFilterNotifier {
  @override
  Future<TrailFilter> build(String filterId) async =>
      buildDefaultTrailFilter(kOfflineTrailFilterValues);
}

class _StubCategories extends CategoryNotifier {
  @override
  List<Category> build() => const [
    Category(id: 'hiking', name: 'Hiking'),
    Category(id: 'biking', name: 'Biking'),
    Category(id: 'skiing', name: 'Skiing'),
  ];
}

final _thisYear = DateTime.now().year;

StatisticsActivity _activity(
  String id,
  DateTime day, {
  String categoryId = 'hiking',
  String? trailId,
  String? name,
  List<String> photos = const [],
  int thumbnail = 0,
  String? polyline,
}) => StatisticsActivity(
  id: id,
  day: day,
  trail: trailId == null
      ? null
      : ListPreviewTrail(
          id: trailId,
          name: name ?? '',
          photos: photos,
          thumbnail: thumbnail,
        ),
  categoryId: categoryId,
  polyline: polyline,
  distance: 10000,
  elevationGain: 500,
  duration: 90000,
);

final _activities = [
  _activity('1', DateTime.utc(_thisYear, 1, 2), trailId: 't1', name: 'Lake'),
  _activity('2', DateTime.utc(_thisYear, 1, 1)),
  _activity(
    '3',
    DateTime.utc(_thisYear - 1, 12, 31),
    categoryId: 'biking',
    trailId: 't3',
    name: 'Forest road',
  ),
];

final _mapped = [
  _activity(
    '1',
    DateTime.utc(_thisYear, 1, 2),
    trailId: 't1',
    name: 'Lake',
    polyline: '_p~iF~ps|U_ulLnnqC',
  ),
  _activity('2', DateTime.utc(_thisYear, 1, 1)),
];

void main() {
  Future<(GoRouter, ProviderContainer)> pumpScreen(
    WidgetTester tester,
    Future<List<StatisticsActivity>> Function() load, {
    double textScale = 1,
    Size size = const Size(400, 900),
    bool settle = true,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [
        statisticsActivitiesProvider.overrideWith((ref) => load()),
        authProvider.overrideWith(_StubAuth.new),
        unitProvider.overrideWithValue('metric'),
        // Keeps the map loading: there is no native map in a test.
        mapStyleJsonProvider.overrideWith((ref) => Completer<String>().future),
        settingsProvider.overrideWith(_NoSettings.new),
        onlineStatusProvider.overrideWithValue(true),
        categoryProvider.overrideWith(_StubCategories.new),
        trailFilterProvider('profile_trail_@tester')
            .overrideWith(_StubFilter.new),
      ],
    );
    addTearDown(container.dispose);

    final router = GoRouter(
      initialLocation: '/profile/statistics',
      routes: [
        GoRoute(
          path: '/profile/statistics',
          builder: (context, state) => const StatisticsScreen(),
        ),
        GoRoute(
          path: '/profile/:handle/trails',
          builder: (context, state) => const Scaffold(),
        ),
        GoRoute(
          path: '/trail/:id',
          builder: (context, state) => const Scaffold(),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: router,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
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
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      // The placeholder of the map never stops moving.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }
    return (router, container);
  }

  Future<void> choose(WidgetTester tester, String menu, String option) async {
    await tester.tap(find.byTooltip(menu));
    await tester.pumpAndSettle();
    await tester.tap(find.text(option).last);
    await tester.pumpAndSettle();
  }

  Future<void> showTrails(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(Tab, 'Trails'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('shows the totals and activities of this year', (tester) async {
    await pumpScreen(tester, () async => _activities);

    expect(find.text('20.00 km'), findsOneWidget);
    expect(find.text('50h'), findsOneWidget, reason: 'hours, not days');
    expect(find.text('Lake'), findsNothing);

    await showTrails(tester);
    expect(find.text('20.00 km'), findsNothing);
    expect(find.text('January'), findsOneWidget);
    expect(find.text('2 activities'), findsOneWidget);
    expect(find.text('Lake'), findsOneWidget);
    expect(find.text('Trail not available'), findsOneWidget);
    expect(find.text('Forest road'), findsNothing);
  });

  testWidgets('"All time" shows every year, with the year in the headings', (
    tester,
  ) async {
    await pumpScreen(tester, () async => _activities);
    await choose(tester, 'Period', 'All time');

    expect(find.text('30.00 km'), findsOneWidget);
    await showTrails(tester);
    expect(find.text('January $_thisYear'), findsOneWidget);
    expect(find.text('December ${_thisYear - 1}'), findsOneWidget);
    expect(find.text('1 activity'), findsOneWidget);
  });

  testWidgets('a filter without a match offers all categories', (tester) async {
    await pumpScreen(tester, () async => _activities);
    await showTrails(tester);

    await tester.tap(find.byTooltip('Category'));
    await tester.pumpAndSettle();
    expect(find.text('Skiing'), findsNothing, reason: 'never used');
    await tester.tap(find.text('Biking'));
    await tester.pumpAndSettle();

    expect(find.text('No activities here'), findsOneWidget);
    expect(find.text('Nothing counted yet'), findsNothing);

    await tester.tap(find.text('Show all categories'));
    await tester.pumpAndSettle();
    expect(find.text('Lake'), findsOneWidget);
  });

  testWidgets('a row opens its trail, one without a trail does nothing', (
    tester,
  ) async {
    final (router, _) = await pumpScreen(tester, () async => _activities);
    await showTrails(tester);

    await tester.tap(find.text('Trail not available'));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/profile/statistics');

    await tester.tap(find.text('Lake'));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/trail/t1');
  });

  testWidgets('shows the cover photo of the trail', (tester) async {
    await pumpScreen(
      tester,
      () async => [
        _activity(
          '1',
          DateTime.utc(_thisYear, 1, 2),
          trailId: 't1',
          name: 'Lake',
          photos: ['first.svg', 'cover.svg'],
          thumbnail: 1,
        ),
      ],
    );

    await showTrails(tester);
    expect(
      tester.widget<WandererPhoto>(find.byType(WandererPhoto)).url,
      'https://example.com/api/v1/files/trails/t1/cover.svg?thumb=600x0',
    );
  });

  testWidgets('without activities it leads to the trails not completed', (
    tester,
  ) async {
    var loads = 0;
    final (router, container) = await pumpScreen(tester, () async {
      loads++;
      return const [];
    });
    expect(find.text('Nothing counted yet'), findsOneWidget);

    await tester.tap(find.text('Trails not completed'));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/profile/@tester/trails');
    expect(
      container
          .read(trailFilterProvider('profile_trail_@tester'))
          .value
          ?.completed,
      isFalse,
    );

    router.pop();
    await tester.pumpAndSettle();
    expect(loads, 2, reason: 'a trail may have been completed there');
  });

  testWidgets('shows the offline state without a connection', (tester) async {
    await pumpScreen(
      tester,
      () => Future.error(
        DioException(
          requestOptions: RequestOptions(),
          type: DioExceptionType.connectionError,
        ),
      ),
    );

    expect(find.byType(WandererOfflineState), findsOneWidget);
  });

  testWidgets('fits a small screen with large text', (tester) async {
    await pumpScreen(
      tester,
      () async => _activities,
      textScale: 2,
      size: const Size(320, 640),
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets('without any route there is no map', (tester) async {
    await pumpScreen(tester, () async => _activities);

    expect(find.byType(TrailCollectionMap), findsNothing);
    expect(find.text('2 activities without a route'), findsOneWidget);
  });

  testWidgets('shows the map, and what is not on it', (tester) async {
    await pumpScreen(tester, () async => _mapped, settle: false);

    expect(find.byType(TrailCollectionMap), findsOneWidget);
    expect(find.byTooltip('Show all routes'), findsOneWidget);
    expect(find.text('20.00 km'), findsOneWidget, reason: 'both are counted');
    expect(find.text('1 activity without a route'), findsOneWidget);
  });

  testWidgets('the sheet covers the map, the button brings it back', (
    tester,
  ) async {
    await pumpScreen(tester, () async => _mapped, settle: false);
    expect(find.text('Map'), findsNothing);

    await tester.fling(find.text('20.00 km'), const Offset(0, -500), 2000);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TrailCollectionMap), findsNothing, reason: 'offstage');
    expect(find.text('Map'), findsNothing, reason: 'only for the list');

    await showTrails(tester);
    expect(find.text('Map'), findsOneWidget);

    await tester.tap(find.text('Map'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Map'), findsNothing);
    expect(find.byType(TrailCollectionMap), findsOneWidget);
    expect(find.byTooltip('Category').hitTestable(), findsOneWidget);
  });

  testWidgets('the map fits a small screen with large text', (tester) async {
    await pumpScreen(
      tester,
      () async => _mapped,
      textScale: 2,
      size: const Size(320, 640),
      settle: false,
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets('the charts show the chosen value', (tester) async {
    await pumpScreen(
      tester,
      () async => _activities,
      size: const Size(400, 1400),
    );
    expect(find.text('By month'), findsOneWidget);
    expect(find.text('By category'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilterChip, 'Duration'));
    await tester.pumpAndSettle();
    expect(find.text('2 activities · 50h'), findsOneWidget);

    final semantics = tester.ensureSemantics();
    final january = find.bySemanticsLabel('January $_thisYear');
    expect(tester.getSemantics(january).value, '50h');
    expect(
      tester.getSemantics(find.bySemanticsLabel('February $_thisYear')).value,
      '0min',
    );
    semantics.dispose();

    await tester.tap(january);
    await tester.pumpAndSettle();
    expect(find.text('January $_thisYear'), findsOneWidget);

    await showTrails(tester);
    await tester.tap(find.widgetWithText(Tab, 'Statistics'));
    await tester.pumpAndSettle();
    expect(
      find.text('2 activities · 50h'),
      findsOneWidget,
      reason: 'the choice is kept',
    );
  });

  testWidgets('all time shows years, one category hides the categories', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      () async => _activities,
      size: const Size(400, 1400),
    );
    await choose(tester, 'Period', 'All time');
    expect(find.text('By year'), findsOneWidget);

    await tester.tap(find.byTooltip('Category'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Biking').last);
    await tester.pumpAndSettle();
    expect(find.text('By year'), findsOneWidget);
    expect(find.text('By category'), findsNothing);
  });

  testWidgets('filters and tabs stay in reach, another tab starts at the top', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      () async => [
        for (var i = 1; i < 28; i++)
          _activity('$i', DateTime.utc(_thisYear, 1, 28 - i)),
      ],
    );
    await showTrails(tester);
    await tester.drag(find.text('January'), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.text('January'), findsNothing);
    expect(find.byTooltip('Period').hitTestable(), findsOneWidget);

    await tester.tap(find.widgetWithText(Tab, 'Statistics'));
    await tester.pumpAndSettle();
    expect(find.text('270.00 km').hitTestable(), findsOneWidget);
  });

  testWidgets('both tabs fit a small screen with large text', (tester) async {
    await pumpScreen(
      tester,
      () async => _activities,
      textScale: 2,
      size: const Size(320, 2400),
    );
    expect(find.text('By category'), findsOneWidget);
    await showTrails(tester);
    expect(find.text('January'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
