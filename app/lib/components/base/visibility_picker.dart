import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/components/base/wanderer_segmented_control.dart';
import 'package:wanderer/i18n/app_localizations.dart';

/// The form field `public` of a trail or list: private or public.
class VisibilityPicker extends StatelessWidget {
  final bool initialValue;
  final ValueChanged<bool>? onChanged;

  const VisibilityPicker({
    super.key,
    required this.initialValue,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return WandererSegmentedControl<bool>(
      name: 'public',
      label: l10n.privacy,
      initialValue: initialValue,
      onChanged: (value) => onChanged?.call(value ?? false),
      segments: [
        WandererSegment(
          value: false,
          label: l10n.private,
          icon: FontAwesomeIcons.lock,
        ),
        WandererSegment(
          value: true,
          label: l10n.public,
          icon: FontAwesomeIcons.globe,
        ),
      ],
    );
  }
}
