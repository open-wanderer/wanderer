import 'package:flutter/material.dart';
import 'package:wanderer/components/moderation/block_effects_list.dart';
import 'package:wanderer/i18n/app_localizations.dart';

/// Asks whether to block [acct]. [onConfirm] runs the block while the dialog
/// stays open and busy; it returns whether the block went through.
///
/// Resolves to true only when the user confirmed and [onConfirm] returned
/// true. The dialog cannot be dismissed while [onConfirm] runs.
Future<bool> showBlockConfirmDialog(
  BuildContext context, {
  required String acct,
  required Future<bool> Function() onConfirm,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (_) => _BlockConfirmDialog(acct: acct, onConfirm: onConfirm),
  );
  return result ?? false;
}

class _BlockConfirmDialog extends StatefulWidget {
  final String acct;
  final Future<bool> Function() onConfirm;

  const _BlockConfirmDialog({required this.acct, required this.onConfirm});

  @override
  State<_BlockConfirmDialog> createState() => _BlockConfirmDialogState();
}

class _BlockConfirmDialogState extends State<_BlockConfirmDialog> {
  bool _busy = false;

  Future<void> _confirm() async {
    setState(() => _busy = true);
    final ok = await widget.onConfirm();
    if (!mounted) return;
    Navigator.of(context).pop(ok);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);

    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(
          l10n.block_confirm_title(widget.acct),
          style: theme.textTheme.titleLarge?.copyWith(
            fontSize: 20,
            fontWeight: FontWeight.w600,
            height: 1.25,
          ),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.block_confirm_lead(widget.acct),
                style: theme.textTheme.bodyLarge,
              ),
              const SizedBox(height: 8),
              const BlockEffectsList(),
            ],
          ),
        ),
        actions: [
          OverflowBar(
            alignment: MainAxisAlignment.end,
            spacing: 8,
            overflowAlignment: OverflowBarAlignment.end,
            overflowSpacing: 8,
            children: [
              TextButton(
                autofocus: true,
                onPressed: _busy
                    ? null
                    : () => Navigator.of(context).pop(false),
                child: Text(l10n.block_cancel),
              ),
              ElevatedButton(
                onPressed: _busy ? null : _confirm,
                style: ElevatedButton.styleFrom(
                  elevation: 0,
                  minimumSize: const Size(0, 48),
                  backgroundColor: theme.colorScheme.primary,
                  foregroundColor: theme.colorScheme.onPrimary,
                  disabledBackgroundColor: theme.colorScheme.primary,
                ),
                child: _busy
                    ? SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 3,
                          semanticsLabel: l10n.blocking_user,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            theme.colorScheme.onPrimary,
                          ),
                        ),
                      )
                    : Text(l10n.block_user),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
