import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wanderer/components/base/wanderer_rich_text_editor.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/util/format.dart';

/// Replaces the rich text editor in widget tests, where no WebView platform is
/// registered. Always null in production.
@visibleForTesting
Widget Function(String initialValue, ValueChanged<String> onChanged)?
debugCommentEditorBuilder;

/// Opens the comment editor: empty for a new comment, or filled with
/// [initialText] (HTML) to edit an existing one.
///
/// The sheet closes once [onSubmit] completes. If it throws, the sheet stays
/// open with the text intact and shows an error.
Future<void> showCommentEditorSheet(
  BuildContext context, {
  String? initialText,
  required Future<void> Function(String html) onSubmit,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // Dragging the sheet down would close it without asking the PopScope below.
    enableDrag: false,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) =>
        _CommentEditorSheet(initialText: initialText, onSubmit: onSubmit),
  );
}

class _CommentEditorSheet extends ConsumerStatefulWidget {
  final String? initialText;
  final Future<void> Function(String html) onSubmit;

  const _CommentEditorSheet({
    required this.initialText,
    required this.onSubmit,
  });

  @override
  ConsumerState<_CommentEditorSheet> createState() =>
      _CommentEditorSheetState();
}

class _CommentEditorSheetState extends ConsumerState<_CommentEditorSheet> {
  final _editorController = WandererRichTextEditorController();
  late String _html = widget.initialText ?? '';
  bool _submitting = false;
  String? _error;

  bool get _isBlank => formatHtmlAsText(_html).isEmpty;

  bool get _hasChanges =>
      widget.initialText == null ? !_isBlank : _html != widget.initialText;

  Future<void> _submit() async {
    final l10n = AppLocalizations.of(context)!;
    if (!ref.read(onlineStatusProvider)) {
      setState(() => _error = l10n.offline_action_unavailable);
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      _html = await _editorController.readHtml() ?? _html;
      if (_isBlank) {
        if (mounted) setState(() => _submitting = false);
        return;
      }
      await widget.onSubmit(_html);
    } catch (e) {
      debugPrint('comment_editor_sheet: saving failed: $e');
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = l10n.error_saving_comment;
      });
      return;
    }
    if (!mounted) return;

    // The discard dialog may have been opened while the request was running.
    final sheet = ModalRoute.of(context);
    Navigator.of(context)
      ..popUntil((route) => route == sheet)
      ..pop();
  }

  Future<void> _confirmDiscard() async {
    final l10n = AppLocalizations.of(context)!;
    final discard = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (ctx) => AlertDialog(
        content: Text(l10n.discard_comment_confirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.discard),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final isNew = widget.initialText == null;

    void onChanged(String html) => setState(() => _html = html);

    return PopScope(
      canPop: !_hasChanges,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmDiscard();
      },
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          16 +
              MediaQuery.viewInsetsOf(context).bottom +
              MediaQuery.paddingOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              isNew ? l10n.add_comment : l10n.edit_comment,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            IgnorePointer(
              ignoring: _submitting,
              child:
                  debugCommentEditorBuilder?.call(_html, onChanged) ??
                  WandererRichTextEditor(
                    controller: _editorController,
                    initialValue: _html,
                    onChanged: onChanged,
                    placeholder: l10n.comment_placeholder,
                    editorHeight: 140,
                  ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: Colors.red.shade400)),
            ],
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  child: Text(l10n.cancel),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: _submitting || _isBlank || !_hasChanges
                      ? null
                      : _submit,
                  child: _submitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(isNew ? l10n.post_comment : l10n.save),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
