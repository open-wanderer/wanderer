import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/components/base/wanderer_actor_search.dart';
import 'package:wanderer/components/base/wanderer_autocomplete.dart';
import 'package:wanderer/components/base/wanderer_offline_banner.dart';
import 'package:wanderer/components/base/wanderer_radio_group.dart';
import 'package:wanderer/components/base/wanderer_range_slider.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/category.dart';
import 'package:wanderer/models/tag.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/trail/category_provider.dart';
import 'package:wanderer/provider/trail/subcategory_provider.dart';
import 'package:wanderer/provider/trail/trail_filter_provider.dart';
import 'package:wanderer/routes/trail_filter_screen.dart';
import 'package:wanderer/util/trail/offline_filter_bounds.dart';

const _filterId = 'map';
const _hike = Category(id: 'hike', name: 'Hiking');

/// A filter that has a value in every section that needs the instance.
TrailFilter _filled() =>
    buildDefaultTrailFilter(kOfflineTrailFilterValues).copyWith(
      tags: const [Tag(name: 'alpine')],
      private: true,
      public: false,
      liked: true,
      completed: true,
    );

class _FilledFilter extends TrailFilterNotifier {
  @override
  Future<TrailFilter> build(String filterId) async {
    defaultFilter = buildDefaultTrailFilter(kOfflineTrailFilterValues);
    return _filled();
  }
}

class _Categories extends CategoryNotifier {
  @override
  Future<List<Category>> build() async => const [_hike];
}

class _SignedOut extends Auth {
  @override
  Future<UserEntity?> build() async => null;
}

class _Screen {
  _Screen(this.tester, this.container);

  final WidgetTester tester;
  final ProviderContainer container;

  AppLocalizations get l10n =>
      AppLocalizations.of(tester.element(find.byType(TrailFilterScreen)))!;

  TrailFilter get filter =>
      container.read(trailFilterProvider(_filterId)).requireValue;

  Future<void> goOffline() async {
    container.read(onlineStatusProvider.notifier).markOffline();
    await tester.pumpAndSettle();
  }

  Future<void> goOnline() async {
    container.read(onlineStatusProvider.notifier).markOnline();
    await tester.pumpAndSettle();
  }

  /// A tile of the visibility or like section, found by its title.
  Finder tile(String title) =>
      find.widgetWithText(CheckboxListTile, title).first;

  CheckboxListTile tileWidget(String title) =>
      tester.widget<CheckboxListTile>(tile(title));

  Finder inert(Finder inner) => find.ancestor(
    of: inner,
    matching: find.byWidgetPredicate((w) => w is IgnorePointer && w.ignoring),
  );

  Finder dimmed(Finder inner) => find.ancestor(
    of: inner,
    matching: find.byWidgetPredicate((w) => w is Opacity && w.opacity == 0.38),
  );

  Finder wrapped(Finder inner) => find.ancestor(
    of: inner,
    matching: find.byWidgetPredicate((w) => w is Opacity && w.opacity < 1),
  );

  Color? labelColor(String text) =>
      tester.widget<Text>(find.text(text)).style?.color;

  Future<void> tapAt(Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder, warnIfMissed: false);
    await tester.pumpAndSettle();
  }

  Set<String> get texts => tester
      .widgetList<Text>(find.byType(Text))
      .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
      .toSet();
}

Future<_Screen> _pump(WidgetTester tester, {bool online = true}) async {
  tester.view.physicalSize = const Size(1200, 4000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final container = ProviderContainer(
    overrides: [
      trailFilterProvider(_filterId).overrideWith(_FilledFilter.new),
      categoryProvider.overrideWith(_Categories.new),
      subcategoryProvider.overrideWithValue(const []),
      authProvider.overrideWith(_SignedOut.new),
      unitProvider.overrideWithValue('metric'),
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
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => const TrailFilterScreen(filterId: _filterId),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return _Screen(tester, container);
}

void main() {
  testWidgets('offline the visibility and like checkboxes cannot be changed', (
    tester,
  ) async {
    final screen = await _pump(tester, online: false);
    final l10n = screen.l10n;

    for (final title in [l10n.public, l10n.private, l10n.shared, l10n.liked]) {
      expect(screen.tileWidget(title).onChanged, isNull, reason: title);
    }
    final before = screen.filter;

    await screen.tapAt(screen.tile(l10n.liked));
    await screen.tapAt(screen.tile(l10n.public));

    expect(screen.filter, before);
    expect(screen.tileWidget(l10n.liked).value, isTrue);
    expect(screen.tileWidget(l10n.private).value, isTrue);
    expect(screen.tileWidget(l10n.public).value, isFalse);
  });

  testWidgets('offline tags, author and completion are inert and dimmed once', (
    tester,
  ) async {
    final screen = await _pump(tester, online: false);
    final l10n = screen.l10n;
    final tags = find.byType(WandererAutocomplete<Tag>);
    final author = find.byType(WandererActorSearch);
    final completion = find.byType(WandererRadioGroup<CompletionStatus>);

    for (final section in [tags, author, completion]) {
      expect(screen.inert(section), findsOneWidget);
      expect(screen.dimmed(section), findsOneWidget);
    }
    expect(screen.inert(find.text(l10n.tags)), findsOneWidget);
    expect(screen.inert(find.text(l10n.author).first), findsOneWidget);
    expect(screen.inert(find.text(l10n.completion_status)), findsOneWidget);
    expect(find.text('alpine'), findsOneWidget);

    final before = screen.filter;
    await screen.tapAt(find.text(l10n.not_completed));
    await screen.tapAt(find.text(l10n.no_preference));
    await screen.tapAt(find.byIcon(FontAwesomeIcons.circleXmark.data));

    expect(screen.filter, before);
    expect(screen.filter.completed, isTrue);
    expect(screen.filter.tags, [const Tag(name: 'alpine')]);
    expect(find.text('alpine'), findsOneWidget);
  });

  testWidgets('offline the sections that are not disabled carry no dimming', (
    tester,
  ) async {
    final screen = await _pump(tester, online: false);
    final l10n = screen.l10n;

    expect(screen.wrapped(find.text(l10n.categories)), findsNothing);
    expect(screen.wrapped(find.text(l10n.difficulty)), findsNothing);
    expect(screen.wrapped(find.text(l10n.distance)), findsNothing);
    expect(screen.wrapped(find.text(l10n.before)), findsNothing);
    expect(screen.wrapped(find.text(l10n.after)), findsNothing);
  });

  testWidgets('offline the checkbox sections dim only their label', (
    tester,
  ) async {
    final screen = await _pump(tester, online: false);
    final l10n = screen.l10n;
    final muted = Theme.of(tester.element(find.byType(TrailFilterScreen)))
        .colorScheme
        .onSurface
        .withValues(alpha: 0.38);

    expect(screen.labelColor(l10n.visibilty_status), muted);
    expect(screen.labelColor(l10n.like_status), muted);
    for (final title in [l10n.public, l10n.private, l10n.shared, l10n.liked]) {
      expect(screen.wrapped(screen.tile(title)), findsNothing, reason: title);
    }
  });

  testWidgets('offline the values stay after the screen is shown and closed', (
    tester,
  ) async {
    final screen = await _pump(tester, online: false);
    final before = screen.filter;

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(screen.filter, before);
    expect(screen.filter.tags, [const Tag(name: 'alpine')]);
    expect(screen.filter.private, isTrue);
    expect(screen.filter.liked, isTrue);
    expect(screen.filter.completed, isTrue);
  });

  testWidgets('a drop while the screen is open keeps the values and a return '
      'enables the controls again', (tester) async {
    final screen = await _pump(tester);
    final l10n = screen.l10n;
    final before = screen.filter;
    expect(screen.tileWidget(l10n.liked).onChanged, isNotNull);
    expect(find.byType(WandererOfflineBanner), findsNothing);

    await screen.goOffline();
    expect(screen.filter, before);
    expect(screen.tileWidget(l10n.liked).onChanged, isNull);
    expect(screen.tileWidget(l10n.liked).value, isTrue);
    expect(find.text('alpine'), findsOneWidget);
    expect(find.text(l10n.offline_filters_banner), findsOneWidget);

    await screen.goOnline();
    expect(screen.filter, before);
    expect(find.byType(WandererOfflineBanner), findsNothing);
    expect(find.text('alpine'), findsOneWidget);
    expect(screen.tileWidget(l10n.liked).onChanged, isNotNull);
    expect(screen.inert(find.byType(WandererActorSearch)), findsNothing);
    await screen.tapAt(screen.tile(l10n.liked));
    expect(screen.filter.liked, isFalse);
  });

  testWidgets('offline categories, difficulty and ranges still change the '
      'filter', (tester) async {
    final screen = await _pump(tester, online: false);
    final l10n = screen.l10n;

    await screen.tapAt(find.widgetWithText(FilterChip, 'Hiking'));
    expect(screen.filter.category, [_hike]);

    await screen.tapAt(find.widgetWithText(FilterChip, l10n.easy));
    expect(screen.filter.difficulty, isNot(contains(TrailDifficulty.easy)));

    final slider = find.byType(WandererRangeSlider).first;
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();
    final box = tester.getRect(slider);
    await tester.dragFrom(
      Offset(box.left + 24, box.center.dy),
      const Offset(200, 0),
    );
    await tester.pumpAndSettle();
    expect(screen.filter.distanceMin, greaterThan(0));
  });

  testWidgets('offline the reset button clears the disabled values too', (
    tester,
  ) async {
    final screen = await _pump(tester, online: false);
    final reset = find.byIcon(FontAwesomeIcons.filterCircleXmark.data);

    expect(
      tester
          .widget<IconButton>(
            find.ancestor(of: reset, matching: find.byType(IconButton)),
          )
          .onPressed,
      isNotNull,
    );
    await screen.tapAt(reset);

    expect(screen.filter.tags, isEmpty);
    expect(screen.filter.liked, isFalse);
    expect(screen.filter.completed, isNull);
    expect(screen.filter.public, isTrue);
  });

  testWidgets('online every control changes the filter as before', (
    tester,
  ) async {
    final screen = await _pump(tester);
    final l10n = screen.l10n;

    for (final section in [
      find.byType(WandererAutocomplete<Tag>),
      find.byType(WandererActorSearch),
      find.byType(WandererRadioGroup<CompletionStatus>),
    ]) {
      expect(screen.inert(section), findsNothing);
      expect(screen.wrapped(section), findsNothing);
    }
    for (final title in [l10n.public, l10n.private, l10n.shared, l10n.liked]) {
      expect(screen.tileWidget(title).onChanged, isNotNull, reason: title);
    }

    await screen.tapAt(screen.tile(l10n.liked));
    expect(screen.filter.liked, isFalse);
    await screen.tapAt(screen.tile(l10n.public));
    expect(screen.filter.public, isTrue);
    await screen.tapAt(find.text(l10n.not_completed));
    expect(screen.filter.completed, isFalse);
    await screen.tapAt(find.byIcon(FontAwesomeIcons.circleXmark.data));
    expect(screen.filter.tags, isEmpty);
  });

  testWidgets(
    'offline shows exactly the text it shows online plus the banner',
    (tester) async {
      final screen = await _pump(tester);
      final banner = screen.l10n.offline_filters_banner;
      final onlineTexts = screen.texts;
      expect(onlineTexts, isNot(contains(banner)));

      await screen.goOffline();

      expect(screen.texts, {...onlineTexts, banner});
    },
  );

  testWidgets('offline a pinned full-width banner sits above the sections', (
    tester,
  ) async {
    final screen = await _pump(tester, online: false);
    final l10n = screen.l10n;
    final text = find.text(l10n.offline_filters_banner);
    final banner = find.byType(WandererOfflineBanner);

    expect(text, findsOneWidget);
    expect(banner, findsOneWidget);
    expect(find.descendant(of: banner, matching: text), findsOneWidget);
    expect(
      tester.getSize(banner).width,
      tester.view.physicalSize.width / tester.view.devicePixelRatio,
    );
    expect(
      tester.getTopLeft(banner).dy,
      lessThan(tester.getTopLeft(find.text(l10n.categories)).dy),
    );
    expect(
      find.ancestor(of: banner, matching: find.byType(Scrollable)),
      findsNothing,
    );
    expect(screen.wrapped(banner), findsNothing);
  });

  testWidgets('online there is no banner', (tester) async {
    final screen = await _pump(tester);

    expect(find.byType(WandererOfflineBanner), findsNothing);
    expect(find.text(screen.l10n.offline_filters_banner), findsNothing);
  });
}
