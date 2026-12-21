import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/components/base/wanderer_button.dart';
import 'package:wanderer/i18n/app_localizations.dart';

enum BlockedContentKind { trail, list, profile }

/// Shown in place of the content of a user the viewer blocked.
class BlockedNotice extends StatelessWidget {
  final BlockedContentKind kind;

  /// The blocked user's handle.
  final String acct;
  final VoidCallback? onUnblock;
  final bool isUnblocking;

  /// Lets the screen move focus to the title once the notice replaces the
  /// content.
  final FocusNode? titleFocusNode;

  const BlockedNotice({
    super.key,
    required this.kind,
    required this.acct,
    required this.onUnblock,
    this.isUnblocking = false,
    this.titleFocusNode,
  });

  String? _body(AppLocalizations l10n) => switch (kind) {
    BlockedContentKind.profile => l10n.blocked_notice_profile,
    BlockedContentKind.trail || BlockedContentKind.list => null,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final secondary = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    final body = _body(l10n);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 16),
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: theme.inputDecorationTheme.fillColor,
            border: Border.all(color: theme.colorScheme.outline),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: FaIcon(FontAwesomeIcons.ban, size: 24, color: secondary),
              ),
              const SizedBox(height: 16),
              Focus(
                focusNode: titleFocusNode,
                child: Semantics(
                  header: true,
                  liveRegion: true,
                  child: Text(
                    l10n.blocked_notice_title,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      height: 1.25,
                    ),
                  ),
                ),
              ),
              if (body != null) ...[
                const SizedBox(height: 8),
                Text(
                  body,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge?.copyWith(color: secondary),
                ),
              ],
              const SizedBox(height: 4),
              Text(
                acct,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: secondary),
              ),
              const SizedBox(height: 24),
              WandererButton(
                primary: true,
                large: true,
                loading: isUnblocking,
                onPressed: onUnblock,
                child: Text(l10n.unblock_user),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
