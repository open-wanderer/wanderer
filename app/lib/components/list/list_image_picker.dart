import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/i18n/app_localizations.dart';

/// The header image of a list in the shape the list page shows it, or a tile
/// to add one.
class ListImagePicker extends StatelessWidget {
  /// Null when the list has no image.
  final ImageProvider? image;
  final VoidCallback onPick;
  final VoidCallback onRemove;

  const ListImagePicker({
    super.key,
    required this.image,
    required this.onPick,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final image = this.image;

    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Material(
        color: theme.inputDecorationTheme.fillColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: theme.colorScheme.outline),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (image != null)
              Image(
                image: image,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const Center(
                  child: FaIcon(FontAwesomeIcons.image, size: 28),
                ),
              )
            else
              InkWell(
                onTap: onPick,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const FaIcon(FontAwesomeIcons.image, size: 28),
                    const SizedBox(height: 8),
                    Text(l10n.list_image_add),
                  ],
                ),
              ),
            if (image != null)
              Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _button(
                        theme,
                        FontAwesomeIcons.pen,
                        l10n.list_image_change,
                        onPick,
                      ),
                      _button(
                        theme,
                        FontAwesomeIcons.trash,
                        l10n.list_image_remove,
                        onRemove,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _button(
    ThemeData theme,
    FaIconData icon,
    String tooltip,
    VoidCallback onPressed,
  ) => IconButton(
    icon: FaIcon(icon, size: 16),
    tooltip: tooltip,
    onPressed: onPressed,
    style: IconButton.styleFrom(backgroundColor: theme.colorScheme.surface),
  );
}
