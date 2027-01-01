import 'package:flutter/widgets.dart';

/// Makes a map without gestures tappable as a whole, e.g. a preview that opens
/// the full map.
///
/// Place it in `MapLibreMap.children` above the markers and below anything
/// that has its own tap, such as the attribution. The native click event is no
/// good here: Android reports it only after the double-tap timeout (300 ms).
class MapTapArea extends StatelessWidget {
  const MapTapArea({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: const SizedBox.expand(),
  );
}
