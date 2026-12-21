import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/theme/colors.dart';

/// An error under a field or in a footer: the text with a leading icon, so the
/// message never depends on its colour alone.
class InlineErrorLine extends StatelessWidget {
  const InlineErrorLine(this.text, {super.key, this.liveRegion = false});

  final String text;

  /// Announces the text when it appears.
  final bool liveRegion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = AppColors.errorText(theme.brightness);

    final line = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          // Centres the icon on the first line of the text.
          padding: const EdgeInsets.only(top: 3),
          child: ExcludeSemantics(
            child: FaIcon(
              FontAwesomeIcons.circleExclamation,
              size: 14,
              color: color,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontSize: 14,
              fontWeight: FontWeight.w400,
              color: color,
            ),
          ),
        ),
      ],
    );

    return liveRegion ? Semantics(liveRegion: true, child: line) : line;
  }
}
