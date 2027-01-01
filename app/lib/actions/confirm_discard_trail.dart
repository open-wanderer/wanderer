/// Shared "discard your changes?" gate for screens that leave unsaved work
/// behind: the trail editor, the route planner and the list editor.
library;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/trail_sync_state.dart';

/// The question to ask before leaving the trail editor, by what is lost.
///
/// A finished recording is stored as a [TrailSyncState.draft] before the editor
/// opens, so leaving loses only the edits and the question says where the
/// recording stays. [saved] is true for any other trail that is already stored,
/// on this device or on the server. Only a trail that exists nowhere else is
/// discarded itself.
String discardTrailMessage(
  AppLocalizations l10n, {
  required TrailSyncState syncState,
  required bool saved,
}) {
  if (syncState == TrailSyncState.draft) {
    return l10n.discard_draft_changes_confirm;
  }
  return saved
      ? l10n.discard_trail_changes_confirm
      : l10n.discard_trail_confirm;
}

/// Asks whether to discard the trail being edited and, if confirmed, leaves
/// the screen — popping when there is a route below, otherwise replacing it
/// with the map.
///
/// Callers wire this to both exits: `PopScope.onPopInvokedWithResult` for the
/// system back gesture, and their app-bar back button, which pops directly
/// and so never reaches the `PopScope`.
///
/// Asks [message] instead of the question about a new, unsaved trail when it is
/// given, and calls [onDiscard] instead of leaving as described above.
Future<void> confirmDiscardTrail(
  BuildContext context, {
  String? message,
  VoidCallback? onDiscard,
}) async {
  final l10n = AppLocalizations.of(context)!;
  final discard = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      content: Text(message ?? l10n.discard_trail_confirm),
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
  if (discard != true || !context.mounted) return;
  if (onDiscard != null) return onDiscard();
  context.canPop() ? context.pop() : context.pushReplacement('/map');
}
