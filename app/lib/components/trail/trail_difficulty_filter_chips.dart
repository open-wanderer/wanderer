import 'package:flutter/material.dart';
import 'package:wanderer/components/base/wanderer_filter_chip.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/trail.dart';

class TrailDifficultyFilterChips extends StatelessWidget {
  const TrailDifficultyFilterChips({
    super.key,
    required this.selectedValues,
    required this.onChanged,
  });

  final List<TrailDifficulty?> selectedValues;
  final ValueChanged<List<TrailDifficulty?>> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return WandererFilterChip<TrailDifficulty?>(
      options: TrailFilter.difficultyOptions,
      selectedValues: selectedValues,
      multiple: true,
      labelBuilder: (difficulty) => switch (difficulty) {
        TrailDifficulty.easy => l10n.easy,
        TrailDifficulty.moderate => l10n.moderate,
        TrailDifficulty.difficult => l10n.difficult,
        null => l10n.no_difficulty,
      },
      onChanged: onChanged,
    );
  }
}
