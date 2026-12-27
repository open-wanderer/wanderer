import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/theme/offline_icon.dart';

/// Banner that says the app is offline while the content below stays usable.
///
/// By default a full-width strip. With [floating] it is raised and rounded
/// like the map tab's search bar and has the same height, so it can take that
/// bar's place. Takes only a plain string — it has no parameter capable of
/// carrying an exception, which keeps raw request errors off screen.
class WandererOfflineBanner extends StatelessWidget {
  final String message;
  final bool floating;

  const WandererOfflineBanner({
    super.key,
    required this.message,
    this.floating = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final icon = FaIcon(
      offlineIcon,
      size: 16,
      color: theme.colorScheme.onSurfaceVariant,
    );

    if (floating) {
      return Material(
        color: theme.colorScheme.surfaceContainerHighest,
        elevation: 4,
        shadowColor: Colors.black26,
        borderRadius: BorderRadius.circular(30),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Row(
            children: [
              SizedBox(width: 24, height: 24, child: Center(child: icon)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      width: double.infinity,
      color: theme.colorScheme.surfaceContainerHighest,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          icon,
          const SizedBox(width: 12),
          Expanded(child: Text(message, style: theme.textTheme.bodySmall)),
        ],
      ),
    );
  }
}
