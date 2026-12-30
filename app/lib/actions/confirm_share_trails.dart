import 'package:flutter/material.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/util/share/trail_access.dart';

/// Asks whether the people in [missing] should see the private trails that are
/// being added to a list they can open. Null when dismissed without an answer.
Future<bool?> confirmShareTrails(
  BuildContext context,
  List<MissingAccess> missing,
) {
  final l10n = AppLocalizations.of(context)!;
  final names = {for (final entry in missing) entry.reader.name};
  final trails = {for (final entry in missing) entry.trailId};
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      content: SingleChildScrollView(
        child: Text(
          l10n.share_new_trails_confirm(trails.length, names.join(', ')),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(l10n.dont_share),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(l10n.share),
        ),
      ],
    ),
  );
}
