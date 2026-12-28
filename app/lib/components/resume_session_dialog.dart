import 'package:flutter/material.dart';
import 'package:wanderer/i18n/app_localizations.dart';

/// Asks whether to resume a saved navigation or recording session.
///
/// Returns true for Resume and false for Cancel. Declining deletes the session,
/// so it takes a tap on Cancel: a tap outside and the back gesture do not close
/// the dialog. Null means it was removed without an answer, for example by a
/// route change, and must not be read as declining.
Future<bool?> showResumeSessionDialog(
  BuildContext context, {
  required String Function(AppLocalizations l10n) prompt,
}) {
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogCtx) {
      final l10n = AppLocalizations.of(dialogCtx)!;
      return PopScope(
        canPop: false,
        child: AlertDialog(
          content: Text(prompt(l10n)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(false),
              child: Text(l10n.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(true),
              child: Text(l10n.resume),
            ),
          ],
        ),
      );
    },
  );
}
