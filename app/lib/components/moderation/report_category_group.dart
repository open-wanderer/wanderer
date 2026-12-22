import 'package:flutter/material.dart';
import 'package:wanderer/components/base/inline_error_line.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/report.dart';

/// The legend and the five categories of a report as one radio group. None is
/// chosen until the user picks one.
class ReportCategoryGroup extends StatelessWidget {
  const ReportCategoryGroup({
    super.key,
    required this.value,
    required this.onChanged,
    required this.focusNodes,
    this.enabled = true,
    this.error,
    this.description,
  });

  final ReportCategory? value;
  final ValueChanged<ReportCategory> onChanged;

  /// One focus node per category, so the form can focus the first row or the
  /// chosen one.
  final Map<ReportCategory, FocusNode> focusNodes;
  final bool enabled;

  /// Shown between the legend and the options.
  final String? error;

  /// Read out with the group, for a refusal that names the chosen category.
  final String? description;

  static String label(AppLocalizations l10n, ReportCategory category) =>
      switch (category) {
        ReportCategory.spam => l10n.report_category_spam,
        ReportCategory.illegal => l10n.report_category_illegal,
        ReportCategory.harassment => l10n.report_category_harassment,
        ReportCategory.sexual => l10n.report_category_sexual,
        ReportCategory.other => l10n.report_category_other,
      };

  static String _hint(AppLocalizations l10n, ReportCategory category) =>
      switch (category) {
        ReportCategory.spam => l10n.report_category_spam_hint,
        ReportCategory.illegal => l10n.report_category_illegal_hint,
        ReportCategory.harassment => l10n.report_category_harassment_hint,
        ReportCategory.sexual => l10n.report_category_sexual_hint,
        ReportCategory.other => l10n.report_category_other_hint,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final fill = theme.inputDecorationTheme.fillColor;
    final activeColor = theme.brightness == Brightness.dark
        ? theme.colorScheme.onSurface
        : theme.colorScheme.primary;
    final secondary = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    final categories = ReportCategory.values;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: Text(
            l10n.report_category_label,
            style: theme.textTheme.bodyLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (error != null) ...[
          const SizedBox(height: 8),
          InlineErrorLine(error!),
        ],
        const SizedBox(height: 8),
        Semantics(
          container: true,
          explicitChildNodes: true,
          label: l10n.report_category_label,
          hint: description,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: theme.colorScheme.outline),
              borderRadius: BorderRadius.circular(12),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(11),
              child: RadioGroup<ReportCategory>(
                groupValue: value,
                onChanged: (category) {
                  if (category != null && enabled) onChanged(category);
                },
                child: Column(
                  children: [
                    for (var i = 0; i < categories.length; i++) ...[
                      if (i > 0)
                        Divider(
                          height: 1,
                          thickness: 1,
                          color: theme.colorScheme.outline,
                        ),
                      RadioListTile<ReportCategory>(
                        value: categories[i],
                        enabled: enabled,
                        focusNode: focusNodes[categories[i]],
                        controlAffinity: ListTileControlAffinity.leading,
                        activeColor: activeColor,
                        tileColor: value == categories[i]
                            ? fill
                            : Colors.transparent,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        minTileHeight: 64,
                        title: Text(
                          label(l10n, categories[i]),
                          style: theme.textTheme.bodyLarge,
                        ),
                        subtitle: Text(
                          _hint(l10n, categories[i]),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: secondary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
