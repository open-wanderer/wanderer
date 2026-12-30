import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/i18n/app_localizations.dart';

/// Tells the user that they have reached the end of the trail.
class ArrivalBanner extends StatelessWidget {
  const ArrivalBanner({
    super.key,
    required this.onClose,
    required this.canSave,
    required this.saving,
    required this.onSave,
  });

  /// Hides the banner; navigation and recording go on.
  final VoidCallback onClose;

  final bool canSave;
  final bool saving;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final localizations = AppLocalizations.of(context)!;
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            const FaIcon(
              FontAwesomeIcons.circleCheck,
              color: Colors.greenAccent,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    localizations.you_have_arrived,
                    style: textTheme.titleLarge,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    localizations.reached_end_of_trail,
                    style: textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.close),
              tooltip: localizations.close,
              onPressed: onClose,
            ),
          ],
        ),
        if (canSave) ...[
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: saving ? null : onSave,
            icon: saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const FaIcon(FontAwesomeIcons.floppyDisk, size: 16),
            label: Text(localizations.save_track),
          ),
        ],
      ],
    );
  }
}
