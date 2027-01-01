import 'package:flutter/material.dart';

/// A chip above a list that opens or toggles a filter.
class WandererFilterButton extends StatelessWidget {
  final String label;
  final IconData icon;

  /// Whether the filter differs from its default.
  final bool active;
  final VoidCallback onPressed;
  final String? tooltip;

  const WandererFilterButton({
    super.key,
    required this.label,
    required this.icon,
    required this.active,
    required this.onPressed,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = active ? colors.onPrimaryContainer : colors.onSurface;
    return ActionChip(
      tooltip: tooltip,
      backgroundColor: active
          ? colors.primaryContainer
          : colors.secondaryContainer,
      labelStyle: TextStyle(color: foreground),
      avatar: Icon(icon, size: 16, color: foreground),
      label: Text(label),
      onPressed: onPressed,
      shape: const StadiumBorder(side: BorderSide(color: Colors.transparent)),
    );
  }
}
