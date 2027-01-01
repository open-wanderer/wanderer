import 'package:collection/collection.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:wanderer/components/base/wanderer_empty_state.dart';
import 'package:wanderer/components/base/wanderer_error.dart';
import 'package:wanderer/components/base/wanderer_filter_button.dart';
import 'package:wanderer/components/base/wanderer_filter_chip.dart';
import 'package:wanderer/components/base/wanderer_filter_sheet.dart';
import 'package:wanderer/components/base/wanderer_offline_state.dart';
import 'package:wanderer/components/category/category_icon.dart';
import 'package:wanderer/components/profile/timeline_spine.dart'
    show timelineMutedColor;
import 'package:wanderer/components/statistics/statistics_charts.dart';
import 'package:wanderer/components/statistics/statistics_map_sheet.dart';
import 'package:wanderer/components/trail/trail_thumbnail.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/category.dart';
import 'package:wanderer/models/feed_item.dart' show ListPreviewTrail;
import 'package:wanderer/models/statistics_activity.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/profile/statistics_provider.dart';
import 'package:wanderer/provider/trail/category_provider.dart';
import 'package:wanderer/provider/trail/trail_filter_provider.dart';
import 'package:wanderer/util/format.dart';
import 'package:wanderer/util/timeline.dart';
import 'package:wanderer/util/statistics.dart';
import 'package:wanderer/util/statistics_map.dart';
import 'package:wanderer/util/trail/route_location.dart';

/// Looks back at the user's own activities.
class StatisticsScreen extends ConsumerStatefulWidget {
  const StatisticsScreen({super.key});

  @override
  ConsumerState<StatisticsScreen> createState() => _StatisticsScreenState();
}

/// A chosen year, or all of them when [year] is null.
typedef _Period = ({int? year});

class _StatisticsScreenState extends ConsumerState<StatisticsScreen>
    with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 2, vsync: this);

  /// Null until the user picks one: the default depends on the activities.
  _Period? _period;
  String? _categoryId;
  StatisticsMeasure _measure = StatisticsMeasure.activities;
  StatisticsMapData? _mapData;

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    ref.invalidate(statisticsActivitiesProvider);
    try {
      await ref.read(statisticsActivitiesProvider.future);
    } catch (_) {
      // Shown by the screen.
    }
  }

  Future<void> _showNotCompleted(String username) async {
    final filter = trailFilterProvider('profile_trail_@$username');
    try {
      await ref.read(filter.future);
      ref
          .read(filter.notifier)
          .updateFilter((f) => f.copyWith(completed: false));
    } catch (_) {
      // Without the filter the list shows all trails, which still helps.
    }
    if (!mounted) return;
    await context.push('/profile/@$username/trails');
    // Trails were probably marked as completed there.
    if (mounted) ref.invalidate(statisticsActivitiesProvider);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(
        scrolledUnderElevation: 0,
        leading: BackButton(onPressed: () => context.pop()),
        title: Text(l10n.statistics),
      ),
      body: _buildBody(l10n),
    );
  }

  Widget _buildBody(AppLocalizations l10n) {
    final async = ref.watch(statisticsActivitiesProvider);
    final activities = async.value;

    if (activities == null) {
      final error = async.error;
      if (async.isLoading || error == null) {
        return const Center(child: CircularProgressIndicator());
      }
      final offline =
          !ref.watch(onlineStatusProvider) ||
          (error is DioException && isConnectionFailure(error));
      if (!offline) return WandererError(err: error, stack: async.stackTrace);
      return WandererOfflineState(
        title: l10n.offline_title,
        body: l10n.offline_statistics_body,
        retryLabel: l10n.offline_try_again,
        onRetry: _refresh,
      );
    }

    final routes = ref.watch(statisticsRoutesProvider);
    if (activities.isNotEmpty && routes.isNotEmpty) {
      return _buildActivities(l10n, activities, routes);
    }
    // Without any route there is no map, only the list.
    return RefreshIndicator(
      color: Theme.of(context).colorScheme.onSurface,
      onRefresh: _refresh,
      child: activities.isEmpty
          ? _buildNothingCounted(l10n)
          : _buildActivities(l10n, activities, routes),
    );
  }

  Widget _buildNothingCounted(AppLocalizations l10n) {
    final username = ref.watch(authProvider).value?.preferredUsername;
    return WandererEmptyState(
      icon: FontAwesomeIcons.chartSimple,
      title: l10n.statistics_empty_title,
      body: l10n.statistics_empty_body,
      actionLabel: username == null ? null : l10n.statistics_empty_action,
      onAction: username == null ? null : () => _showNotCompleted(username),
    );
  }

  Widget _buildActivities(
    AppLocalizations l10n,
    List<StatisticsActivity> activities,
    Map<String, List<ml.Geographic>> routes,
  ) {
    final now = DateTime.now();
    final defaultYear = defaultStatisticsYear(activities, now);
    final year = _period == null ? defaultYear : _period!.year;
    final shown = filterStatistics(
      activities,
      year: year,
      categoryId: _categoryId,
    );

    final used = {for (final a in activities) a.categoryId};
    final locale = Localizations.localeOf(context);
    final categories = [
      for (final c in ref.watch(categoryProvider).value ?? const <Category>[])
        if (used.contains(c.id) || c.id == _categoryId) c,
    ];
    final category = categories.firstWhereOrNull((c) => c.id == _categoryId);

    final filters = Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          _ChoiceFilter<Category?>(
            title: l10n.category,
            icon: Icons.category_outlined,
            isActive: _categoryId != null,
            value: category,
            options: [null, ...categories],
            labelOf: (c) =>
                c?.displayName(locale) ?? l10n.statistics_all_categories,
            avatarOf: (c, color) =>
                c == null ? null : categoryFilterAvatar(c, color: color),
            onSelected: (c) => setState(() => _categoryId = c?.id),
          ),
          _ChoiceFilter<int?>(
            title: l10n.statistics_period,
            icon: Icons.calendar_today_outlined,
            isActive: year != defaultYear,
            value: year,
            options: [...statisticsYears(activities, now), null],
            labelOf: (y) => y?.toString() ?? l10n.statistics_all_time,
            onSelected: (y) => setState(() => _period = (year: y)),
          ),
        ],
      ),
    );

    final map = _mapDataOf(shown, routes);

    final slivers = [
      // Stays at the top, so that the tabs are in reach in a long list.
      PinnedHeaderSliver(
        child: Material(
          color: Theme.of(context).canvasColor,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [filters, _buildTabs(l10n)],
          ),
        ),
      ),
      if (shown.isEmpty)
        SliverFillRemaining(
          child: WandererEmptyState(
            icon: FontAwesomeIcons.chartSimple,
            title: l10n.statistics_no_match_title,
            body: l10n.statistics_no_match_body,
            actionLabel: _categoryId == null
                ? null
                : l10n.statistics_show_all_categories,
            onAction: _categoryId == null
                ? null
                : () => setState(() => _categoryId = null),
          ),
        )
      else if (_tabs.index == 0)
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          sliver: SliverList.list(
            children: [
              _Totals(statisticsTotals(shown), withoutRoute: map.withoutRoute),
              const SizedBox(height: 24),
              StatisticsCharts(
                activities: shown,
                year: year,
                showCategories: _categoryId == null,
                measure: _measure,
                onMeasureChanged: (m) => setState(() => _measure = m),
              ),
            ],
          ),
        )
      else
        for (final month in groupByMonth(shown)) ...[
          SliverToBoxAdapter(
            child: _MonthHeading(month, showYear: year == null),
          ),
          SliverList.builder(
            itemCount: month.activities.length,
            itemBuilder: (context, index) =>
                _ActivityRow(month.activities[index]),
          ),
        ],
      SliverToBoxAdapter(
        child: SizedBox(height: MediaQuery.paddingOf(context).bottom + 24),
      ),
    ];

    if (routes.isEmpty) {
      return CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: slivers,
      );
    }
    return StatisticsMapSheet(
      data: map,
      slivers: slivers,
      // Only the list is long enough to need a way back.
      showMapButton: _tabs.index == 1,
    );
  }

  Widget _buildTabs(AppLocalizations l10n) {
    final style = Theme.of(context).textTheme.labelLarge;
    return Builder(
      builder: (context) => TabBar(
        controller: _tabs,
        labelStyle: style?.copyWith(fontWeight: FontWeight.w600),
        unselectedLabelStyle: style,
        dividerHeight: 0,
        onTap: (_) {
          // Both tabs share one scroll position.
          Scrollable.of(context).position.jumpTo(0);
          setState(() {});
        },
        tabs: [
          Tab(text: l10n.statistics),
          Tab(text: l10n.trail(2)),
        ],
      ),
    );
  }

  /// Kept while the same activities are shown: the map compares its lines by
  /// identity, and indexing is not free.
  StatisticsMapData _mapDataOf(
    List<StatisticsActivity> shown,
    Map<String, List<ml.Geographic>> routes,
  ) {
    final current = _mapData;
    if (current != null &&
        identical(current.routes, routes) &&
        listEquals(current.activities, shown)) {
      return current;
    }
    return _mapData = StatisticsMapData(shown, routes);
  }
}

/// Shows the current choice and opens a sheet with the [options].
class _ChoiceFilter<T> extends StatelessWidget {
  final String title;
  final IconData icon;

  /// Whether the choice differs from the default.
  final bool isActive;
  final T value;
  final List<T> options;
  final String Function(T) labelOf;
  final Widget? Function(T, Color)? avatarOf;
  final ValueChanged<T> onSelected;

  const _ChoiceFilter({
    required this.title,
    required this.icon,
    required this.isActive,
    required this.value,
    required this.options,
    required this.labelOf,
    required this.onSelected,
    this.avatarOf,
  });

  @override
  Widget build(BuildContext context) {
    return WandererFilterButton(
      tooltip: title,
      icon: icon,
      label: labelOf(value),
      active: isActive,
      onPressed: () => showWandererFilterSheet(
        context: context,
        initialSize: 0.4,
        builder: _buildSheet,
      ),
    );
  }

  Widget _buildSheet(BuildContext context, ScrollController controller) {
    final theme = Theme.of(context);
    final avatarOf = this.avatarOf;
    return WandererFilterSheet(
      title: title,
      controller: controller,
      children: [
        const SizedBox(height: 12),
        WandererFilterChip<T>(
          options: options,
          selectedValues: [value],
          labelBuilder: labelOf,
          avatarBuilder: avatarOf == null
              ? null
              : (option, selected) => avatarOf(
                  option,
                  theme.brightness == Brightness.light
                      ? (selected
                            ? theme.colorScheme.surface
                            : theme.primaryColor)
                      : theme.colorScheme.onSurface,
                ),
          onChanged: (selected) {
            Navigator.of(context).pop();
            // Empty when the current choice was tapped again.
            if (selected.isNotEmpty) onSelected(selected.first);
          },
        ),
      ],
    );
  }
}

/// The four totals, two in a row.
class _Totals extends ConsumerWidget {
  final StatisticsTotals totals;

  /// Activities that count but are not on the map.
  final int withoutRoute;

  const _Totals(this.totals, {required this.withoutRoute});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final unit = ref.watch(unitProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        for (final pair in StatisticsMeasure.values.slices(2))
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 16,
            children: [
              for (final measure in pair)
                Expanded(
                  child: _Total(
                    statisticsLabel(measure, l10n),
                    formatStatistic(measure, measure.of(totals), unit),
                  ),
                ),
            ],
          ),
        if (withoutRoute > 0)
          Text(
            l10n.statistics_without_route(withoutRoute),
            style: TextStyle(fontSize: 14, color: timelineMutedColor(context)),
          ),
      ],
    );
  }
}

class _Total extends StatelessWidget {
  final String label;
  final String value;

  const _Total(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Large numbers get smaller instead of breaking in the middle.
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
            ),
          ),
          Text(
            label,
            style: TextStyle(fontSize: 14, color: timelineMutedColor(context)),
          ),
        ],
      ),
    );
  }
}

class _MonthHeading extends StatelessWidget {
  final StatisticsMonth month;

  /// With all years on the screen, the name of the month is not enough.
  final bool showYear;

  const _MonthHeading(this.month, {required this.showYear});

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).toString();
    final format = showYear
        ? DateFormat.yMMMM(locale)
        : DateFormat.MMMM(locale);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
      child: MergeSemantics(
        child: Semantics(
          header: true,
          // Wraps where large text does not fit side by side.
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            children: [
              Text(
                toBeginningOfSentenceCase(format.format(month.month), locale),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                AppLocalizations.of(context)!
                    .statistics_activity_count(month.activities.length),
                style: TextStyle(
                  fontSize: 14,
                  color: timelineMutedColor(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActivityRow extends ConsumerWidget {
  final StatisticsActivity activity;

  const _ActivityRow(this.activity);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final unit = ref.watch(unitProvider);
    final locale = Localizations.localeOf(context).toString();
    final trail = activity.trail;
    return InkWell(
      onTap: trail == null
          ? null
          : () => context.push(recordLocation('/trail', trail.id)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            _Thumbnail(trail),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    trail?.name ?? l10n.statistics_trail_unavailable,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      DateFormat.MMMEd(locale).format(activity.day),
                      formatDistance(activity.distance, unit: unit),
                      formatElevation(activity.elevationGain, unit: unit),
                    ].join(' · '),
                    style: TextStyle(
                      fontSize: 14,
                      color: timelineMutedColor(context),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The trail's cover photo, as in the lists of trails.
class _Thumbnail extends ConsumerWidget {
  final ListPreviewTrail? trail;

  const _Thumbnail(this.trail);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final trail = this.trail;
    final server = ref.watch(authProvider).value?.serverUrl;
    final url = trail == null || server == null
        ? null
        : trail.getFileUrl(
            server,
            coverFirst(trail.photos, trail.thumbnail).firstOrNull,
            thumb: '600x0',
          );
    return TrailThumbnail(networkUrl: url, size: 56);
  }
}
