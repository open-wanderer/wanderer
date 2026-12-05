/// Shared "discard this trail?" gate for screens that leave unsaved work
/// behind: the trail editor and the route planner.
library;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/i18n/app_localizations.dart';

/// Confirms leaving a new route or discarding only unsaved edits to an
/// existing route. The wording does not alter the exit: pop when there is a
/// route below, otherwise replace with the map.
///
/// Callers wire this to both exits: `PopScope.onPopInvokedWithResult` for the
/// system back gesture, and their app-bar back button, which pops directly
/// and so never reaches the `PopScope`.
Future<void> confirmDiscardTrail(
  BuildContext context, {
  bool unsavedChangesOnly = false,
}) async {
  final l10n = AppLocalizations.of(context)!;
  final discard = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      content: Text(
        unsavedChangesOnly
            ? l10n.discard_unsaved_changes_confirm
            : l10n.discard_trail_confirm,
      ),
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
  if (discard == true && context.mounted) {
    context.canPop() ? context.pop() : context.pushReplacement('/map');
  }
}
