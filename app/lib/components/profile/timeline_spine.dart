import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:intl/intl.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/theme/colors.dart';

const double _kSpineWidth = 36;
const double _kNodeSize = 22;
const double _kDayDotSize = 14;
const double _kLineX = _kNodeSize / 2;

Color timelineLineColor(BuildContext context) =>
    Theme.of(context).dividerTheme.color ?? Theme.of(context).dividerColor;

Color timelineMutedColor(BuildContext context) =>
    Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.65);

/// A row on the timeline: [node] on the vertical line and [child] beside it.
///
/// Every row draws its own part of the line, so that the timeline can be a
/// lazy list and still look like one line.
class TimelineSpineRow extends StatelessWidget {
  final Widget node;
  final Widget child;

  /// Whether the line starts or ends at this row's node.
  final bool isFirst;
  final bool isLast;

  const TimelineSpineRow({
    super.key,
    required this.node,
    required this.child,
    this.isFirst = false,
    this.isLast = false,
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _LinePainter(
        color: timelineLineColor(context),
        isFirst: isFirst,
        isLast: isLast,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: _kSpineWidth,
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: _kNodeSize,
                child: Center(heightFactor: 1, child: node),
              ),
            ),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

class _LinePainter extends CustomPainter {
  final Color color;
  final bool isFirst;
  final bool isLast;

  const _LinePainter({
    required this.color,
    required this.isFirst,
    required this.isLast,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const nodeCenter = _kNodeSize / 2;
    canvas.drawLine(
      Offset(_kLineX, isFirst ? nodeCenter : 0),
      Offset(_kLineX, isLast ? nodeCenter : size.height),
      Paint()
        ..color = color
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      old.color != color || old.isFirst != isFirst || old.isLast != isLast;
}

/// The round icon that marks a post, or the end of the timeline.
class TimelineNode extends StatelessWidget {
  final FaIconData icon;
  final bool isEnd;

  const TimelineNode({super.key, required this.icon, this.isEnd = false});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final end = isDark ? AppColors.timelineEndDark : AppColors.timelineEndLight;
    return Container(
      width: _kNodeSize,
      height: _kNodeSize,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isEnd
            ? Theme.of(context).colorScheme.surface
            : isDark
            ? AppColors.timelineNodeDark
            : AppColors.timelineNodeLight,
        border: Border.all(color: isEnd ? end : timelineLineColor(context)),
      ),
      child: ExcludeSemantics(
        child: FaIcon(
          icon,
          size: 9,
          color: isEnd ? end : timelineMutedColor(context),
        ),
      ),
    );
  }
}

/// The heading of a day: Today, Yesterday or the date.
class TimelineDayRow extends StatelessWidget {
  final DateTime day;
  final bool isFirst;

  const TimelineDayRow({super.key, required this.day, this.isFirst = false});

  String _label(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final now = DateTime.now();
    if (day == DateTime(now.year, now.month, now.day)) return l10n.today;
    if (day == DateTime(now.year, now.month, now.day - 1)) {
      return l10n.yesterday;
    }
    final locale = Localizations.localeOf(context).toString();
    return (day.year == now.year
            ? DateFormat.MMMMEEEEd(locale)
            : DateFormat.yMMMMEEEEd(locale))
        .format(day);
  }

  @override
  Widget build(BuildContext context) {
    return TimelineSpineRow(
      isFirst: isFirst,
      node: SizedBox(
        height: _kNodeSize,
        child: Center(
          child: Container(
            width: _kDayDotSize,
            height: _kDayDotSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Theme.of(context).colorScheme.surface,
              border: Border.all(color: timelineMutedColor(context), width: 2),
            ),
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.only(top: 2, bottom: 12),
        child: Semantics(
          header: true,
          child: Text(
            _label(context),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: timelineMutedColor(context),
            ),
          ),
        ),
      ),
    );
  }
}
