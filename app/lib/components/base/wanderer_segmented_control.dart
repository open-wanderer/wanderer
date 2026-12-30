import 'package:flutter/material.dart';
import 'package:flutter_form_builder/flutter_form_builder.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

class WandererSegment<T> {
  final T value;
  final String label;
  final FaIconData? icon;

  const WandererSegment({required this.value, required this.label, this.icon});
}

/// A choice between a few values that are all visible at once.
///
/// Use it instead of a switch when both states need a name: each label stays
/// put, so it can't be mistaken for what a tap would do.
class WandererSegmentedControl<T> extends FormBuilderField<T> {
  WandererSegmentedControl({
    super.key,
    required super.name,
    super.initialValue,
    super.onChanged,
    required String label,
    required List<WandererSegment<T>> segments,
  }) : super(
         builder: (field) {
           final theme = Theme.of(field.context);
           return Column(
             crossAxisAlignment: CrossAxisAlignment.start,
             children: [
               Padding(
                 padding: const EdgeInsets.only(bottom: 4),
                 child: Text(
                   label,
                   style: theme.textTheme.bodySmall?.copyWith(
                     fontWeight: FontWeight.w600,
                     color: theme.colorScheme.onSurface,
                   ),
                 ),
               ),
               Container(
                 padding: const EdgeInsets.all(4),
                 decoration: BoxDecoration(
                   color: theme.inputDecorationTheme.fillColor,
                   borderRadius: BorderRadius.circular(12),
                   border: Border.all(color: theme.colorScheme.outline),
                 ),
                 child: Row(
                   mainAxisSize: MainAxisSize.min,
                   spacing: 4,
                   children: [
                     for (final segment in segments)
                       Flexible(
                         child: _Segment(
                           label: segment.label,
                           icon: segment.icon,
                           selected: field.value == segment.value,
                           onTap: () => field.didChange(segment.value),
                         ),
                       ),
                   ],
                 ),
               ),
             ],
           );
         },
       );
}

class _Segment extends StatelessWidget {
  final String label;
  final FaIconData? icon;
  final bool selected;
  final VoidCallback onTap;

  const _Segment({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final color = selected
        ? colors.onSurface
        : colors.onSurface.withValues(alpha: 0.6);

    return Semantics(
      button: true,
      inMutuallyExclusiveGroup: true,
      checked: selected,
      child: Material(
        color: selected ? colors.surface : Colors.transparent,
        elevation: selected ? 1 : 0,
        shadowColor: Colors.black26,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(
            color: selected ? colors.outline : Colors.transparent,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    FaIcon(icon, size: 14, color: color),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(color: color, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
