import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/components/base/inline_error_line.dart';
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

  /// Loads the content for this visit. Without it the notice has no
  /// "Show anyway".
  final VoidCallback? onShowAnyway;

  /// Whether the content is being loaded.
  final bool isRevealing;

  /// Whether loading the content failed in a way a new try can fix.
  final bool hasRevealError;

  /// Whether the server no longer returns the content, so a new try cannot
  /// help and "Show anyway" is left out.
  final bool isUnavailable;

  /// Lets the screen return focus to "Show anyway" after a failed try.
  final FocusNode? showAnywayFocusNode;

  const BlockedNotice({
    super.key,
    required this.kind,
    required this.acct,
    required this.onUnblock,
    this.isUnblocking = false,
    this.titleFocusNode,
    this.onShowAnyway,
    this.isRevealing = false,
    this.hasRevealError = false,
    this.isUnavailable = false,
    this.showAnywayFocusNode,
  });

  String? _body(AppLocalizations l10n) => switch (kind) {
    BlockedContentKind.profile => l10n.blocked_notice_profile,
    BlockedContentKind.list => l10n.blocked_notice_list,
    BlockedContentKind.trail => null,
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
              if (isUnavailable || hasRevealError) ...[
                InlineErrorLine(
                  isUnavailable
                      ? l10n.blocked_reveal_unavailable
                      : l10n.error_showing_blocked_content,
                  liveRegion: true,
                ),
                const SizedBox(height: 16),
              ],
              WandererButton(
                primary: true,
                large: true,
                loading: isUnblocking,
                onPressed: onUnblock,
                child: Text(l10n.unblock_user),
              ),
              if (onShowAnyway != null && !isUnavailable) ...[
                const SizedBox(height: 12),
                Center(
                  child: TextButton(
                    focusNode: showAnywayFocusNode,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: isRevealing || isUnblocking
                        ? null
                        : onShowAnyway,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            l10n.show_anyway,
                            textAlign: TextAlign.center,
                          ),
                        ),
                        if (isRevealing) ...[
                          const SizedBox(width: 8),
                          Semantics(
                            container: true,
                            label: l10n.blocked_content_loading,
                            liveRegion: true,
                            child: const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
