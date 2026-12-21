import 'package:flutter/material.dart';
import 'package:wanderer/i18n/app_localizations.dart';

/// Shown above the content of a blocked user that the viewer chose to see.
/// It says what the server leaves out and offers the way back.
class BlockedRevealBar extends StatelessWidget {
  /// Brings the notice back and drops the loaded content.
  final VoidCallback onHide;
  final VoidCallback? onUnblock;
  final bool isUnblocking;

  const BlockedRevealBar({
    super.key,
    required this.onHide,
    required this.onUnblock,
    this.isUnblocking = false,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    const buttonStyle = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(48, 48)),
    );

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.inputDecorationTheme.fillColor,
        border: Border.all(color: theme.colorScheme.outline),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.blocked_reveal_bar,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontSize: 14,
              fontWeight: FontWeight.w400,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                style: buttonStyle,
                onPressed: isUnblocking ? null : onHide,
                child: Text(l10n.hide_content_again),
              ),
              TextButton(
                style: buttonStyle,
                onPressed: isUnblocking ? null : onUnblock,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(child: Text(l10n.unblock_user)),
                    if (isUnblocking) ...[
                      const SizedBox(width: 8),
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
