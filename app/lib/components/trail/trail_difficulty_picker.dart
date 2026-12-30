import 'package:flutter/material.dart';
import 'package:wanderer/components/base/wanderer_select.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/trail.dart';

class TrailDifficultyPicker extends StatelessWidget {
  static const fieldName = 'difficulty';

  final TrailDifficulty? difficulty;

  const TrailDifficultyPicker({super.key, required this.difficulty});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return WandererSelect<TrailDifficulty?>(
      name: fieldName,
      label: l10n.difficulty,
      initialValue: difficulty,
      items: [
        SelectItem(value: null, label: l10n.no_difficulty),
        SelectItem(value: TrailDifficulty.easy, label: l10n.easy),
        SelectItem(value: TrailDifficulty.moderate, label: l10n.moderate),
        SelectItem(value: TrailDifficulty.difficult, label: l10n.difficult),
      ],
    );
  }
}
