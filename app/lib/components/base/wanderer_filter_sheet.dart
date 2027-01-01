import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

/// Opens the bottom sheet of a filter. [builder] returns a
/// [WandererFilterSheet] with the given scroll controller, which also drags
/// the sheet.
///
/// The sizes are fractions of the screen's height.
Future<void> showWandererFilterSheet({
  required BuildContext context,
  required ScrollableWidgetBuilder builder,
  double initialSize = 0.5,
  double maxSize = 0.9,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
  ),
  builder: (context) => DraggableScrollableSheet(
    initialChildSize: initialSize,
    minChildSize: 0.3,
    maxChildSize: maxSize,
    expand: false,
    builder: builder,
  ),
);

/// The content of a filter's bottom sheet: a title with a close button, and
/// [children] below it.
class WandererFilterSheet extends StatelessWidget {
  final String title;
  final ScrollController controller;
  final List<Widget> children;

  const WandererFilterSheet({
    super.key,
    required this.title,
    required this.controller,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      controller: controller,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const FaIcon(FontAwesomeIcons.xmark, size: 18),
                ),
              ],
            ),
            ...children,
          ],
        ),
      ),
    );
  }
}
