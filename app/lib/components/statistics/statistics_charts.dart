import 'package:collection/collection.dart';
import 'package:duration/duration.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:wanderer/components/base/wanderer_filter_chip.dart';
import 'package:wanderer/components/category/category_icon.dart';
import 'package:wanderer/components/map/trail_layer.dart' show kTrailRouteColor;
import 'package:wanderer/components/profile/timeline_spine.dart'
    show timelineMutedColor;
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/category.dart';
import 'package:wanderer/models/statistics_activity.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/trail/category_provider.dart';
import 'package:wanderer/util/format.dart';
import 'package:wanderer/util/statistics.dart';

/// The route color, lighter on the dark theme to stay visible there.
Color _barColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xff8b98f0)
    : kTrailRouteColor;

String statisticsLabel(StatisticsMeasure measure, AppLocalizations l10n) =>
    switch (measure) {
      StatisticsMeasure.activities => l10n.statistics_activities,
      StatisticsMeasure.distance => l10n.distance,
      StatisticsMeasure.elevationGain => l10n.elevation_gain,
      StatisticsMeasure.duration => l10n.duration,
    };

String formatStatistic(StatisticsMeasure measure, double value, String unit) =>
    switch (measure) {
      StatisticsMeasure.activities => '${value.round()}',
      StatisticsMeasure.distance => formatDistance(value, unit: unit),
      StatisticsMeasure.elevationGain => formatElevation(value, unit: unit),
      // In hours at most: a sum in days would read like days on the trail.
      StatisticsMeasure.duration => Duration(seconds: value.round()).pretty(
        abbreviated: true,
        tersity: DurationTersity.minute,
        upperTersity: DurationTersity.hour,
      ),
    };

/// Charts of [activities], with a choice of what they show.
class StatisticsCharts extends StatelessWidget {
  final List<StatisticsActivity> activities;

  /// The year of all [activities], null for all years.
  final int? year;
  final bool showCategories;
  final StatisticsMeasure measure;
  final ValueChanged<StatisticsMeasure> onMeasureChanged;

  const StatisticsCharts({
    super.key,
    required this.activities,
    required this.year,
    required this.showCategories,
    required this.measure,
    required this.onMeasureChanged,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WandererFilterChip<StatisticsMeasure>(
          options: StatisticsMeasure.values,
          selectedValues: [measure],
          labelBuilder: (m) => statisticsLabel(m, l10n),
          onChanged: (selected) {
            // Empty when the current choice was tapped again.
            if (selected.isNotEmpty) onMeasureChanged(selected.first);
          },
        ),
        _PeriodChart(activities: activities, year: year, measure: measure),
        if (showCategories)
          _CategoryChart(activities: activities, measure: measure),
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  final String text;

  const _Heading(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Semantics(
      header: true,
      child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600)),
    ),
  );
}

/// A label at the start and a value at the end of a line, or below each other
/// where large text does not fit.
class _LabelAndValue extends StatelessWidget {
  final Widget label;
  final String value;

  const _LabelAndValue({required this.label, required this.value});

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 12,
    children: [
      label,
      Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
    ],
  );
}

/// One bar per month, or per year with all years. The line above it shows the
/// total, or the bar that was tapped.
class _PeriodChart extends ConsumerStatefulWidget {
  final List<StatisticsActivity> activities;
  final int? year;
  final StatisticsMeasure measure;

  const _PeriodChart({
    required this.activities,
    required this.year,
    required this.measure,
  });

  @override
  ConsumerState<_PeriodChart> createState() => _PeriodChartState();
}

class _PeriodChartState extends ConsumerState<_PeriodChart> {
  static const _height = 140.0;

  DateTime? _selected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toString();
    final unit = ref.watch(unitProvider);
    final year = widget.year;
    final measure = widget.measure;

    final periods = statisticsPeriods(widget.activities, year: year);
    final selected = periods.firstWhereOrNull((p) => p.start == _selected);
    final max = periods.map((p) => measure.of(p.totals)).maxOrNull ?? 0;

    String nameOf(StatisticsPeriod period) => year == null
        ? '${period.start.year}'
        : toBeginningOfSentenceCase(
            DateFormat.yMMMM(locale).format(period.start),
            locale,
          );
    String valueOf(StatisticsTotals totals) =>
        formatStatistic(measure, measure.of(totals), unit);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Heading(
          year == null ? l10n.statistics_by_year : l10n.statistics_by_month,
        ),
        Semantics(
          liveRegion: selected != null,
          child: _LabelAndValue(
            label: Text(
              selected != null
                  ? nameOf(selected)
                  : year?.toString() ?? l10n.statistics_all_time,
              style: TextStyle(color: timelineMutedColor(context)),
            ),
            value: valueOf(
              selected?.totals ?? statisticsTotals(widget.activities),
            ),
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: _height,
          child: Stack(
            children: [
              ExcludeSemantics(
                child: _buildBars(context, periods, selected, max, locale),
              ),
              // The chart itself says nothing to a screen reader, and its bars
              // are too thin to tap.
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final period in periods)
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: period == selected,
                        label: nameOf(period),
                        value: valueOf(period.totals),
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(
                            () => _selected = period == selected
                                ? null
                                : period.start,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBars(
    BuildContext context,
    List<StatisticsPeriod> periods,
    StatisticsPeriod? selected,
    double max,
    String locale,
  ) {
    final color = _barColor(context);
    final initials = DateFormat('LLLLL', locale);
    // Not every year has room for its name.
    final step = widget.year == null ? (periods.length / 6).ceil() : 1;

    return LayoutBuilder(
      builder: (context, constraints) {
        final slot = constraints.maxWidth / periods.length;
        return BarChart(
          BarChartData(
            // Puts every bar in the middle of its part of the width, where the
            // areas to tap are.
            alignment: BarChartAlignment.spaceAround,
            maxY: max > 0 ? max : 1,
            barTouchData: const BarTouchData(enabled: false),
            borderData: FlBorderData(
              show: true,
              border: Border(
                bottom: BorderSide(
                  color: Theme.of(context).colorScheme.outline,
                ),
              ),
            ),
            gridData: const FlGridData(show: false),
            titlesData: FlTitlesData(
              leftTitles: const AxisTitles(),
              topTitles: const AxisTitles(),
              rightTitles: const AxisTitles(),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 24,
                  getTitlesWidget: (value, meta) {
                    final index = value.toInt();
                    if (index % step != 0) return const SizedBox.shrink();
                    final start = periods[index].start;
                    return Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        widget.year == null
                            ? '${start.year}'
                            : initials.format(start),
                        textScaler: MediaQuery.textScalerOf(context)
                            .clamp(maxScaleFactor: 1.3),
                        style: TextStyle(
                          fontSize: 11,
                          color: timelineMutedColor(context),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            barGroups: [
              for (final (index, period) in periods.indexed)
                BarChartGroupData(
                  x: index,
                  barRods: [
                    BarChartRodData(
                      toY: widget.measure.of(period.totals),
                      width: (slot * 0.6).clamp(2, 24),
                      color: selected == null || period == selected
                          ? color
                          : color.withValues(alpha: 0.35),
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(4),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}

/// One bar per category, with its name and value above it.
class _CategoryChart extends ConsumerWidget {
  final List<StatisticsActivity> activities;
  final StatisticsMeasure measure;

  const _CategoryChart({required this.activities, required this.measure});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context);
    final unit = ref.watch(unitProvider);
    final all = ref.watch(categoryProvider).value ?? const <Category>[];
    final entries = statisticsCategories(activities, measure);
    final max = entries.isEmpty ? 0.0 : measure.of(entries.first.totals);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Heading(l10n.statistics_by_category),
        for (final (:categoryId, :totals) in entries)
          _buildRow(
            context,
            l10n: l10n,
            locale: locale,
            category: all.firstWhereOrNull((c) => c.id == categoryId),
            value: [
              l10n.statistics_activity_count(totals.count),
              if (measure != StatisticsMeasure.activities)
                formatStatistic(measure, measure.of(totals), unit),
            ].join(' · '),
            share: max > 0 ? measure.of(totals) / max : 0,
          ),
      ],
    );
  }

  Widget _buildRow(
    BuildContext context, {
    required AppLocalizations l10n,
    required Locale locale,
    required Category? category,
    required String value,
    required double share,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            _LabelAndValue(
              label: Text.rich(
                TextSpan(
                  children: [
                    if (category != null)
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: categoryFilterAvatar(
                            category,
                            color: timelineMutedColor(context),
                          ),
                        ),
                      ),
                    TextSpan(
                      text:
                          category?.displayName(locale) ??
                          l10n.statistics_no_category,
                    ),
                  ],
                ),
              ),
              value: value,
            ),
            ExcludeSemantics(
              child: LinearProgressIndicator(
                value: share,
                minHeight: 8,
                borderRadius: BorderRadius.circular(4),
                color: _barColor(context),
                backgroundColor: Colors.transparent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
