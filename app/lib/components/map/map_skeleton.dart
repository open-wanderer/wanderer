import 'package:flutter/material.dart';
import 'package:skeletonizer/skeletonizer.dart';

/// Shimmering stand-in for a map. Fades out once [visible] turns false and
/// lets touches through to the map beneath it.
class MapSkeleton extends StatefulWidget {
  const MapSkeleton({super.key, required this.visible});

  final bool visible;

  @override
  State<MapSkeleton> createState() => _MapSkeletonState();
}

class _MapSkeletonState extends State<MapSkeleton> {
  /// The shimmer never stops by itself, so it goes away after the fade.
  late bool _gone = !widget.visible;

  @override
  void didUpdateWidget(covariant MapSkeleton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible) _gone = false;
  }

  @override
  Widget build(BuildContext context) {
    if (_gone) return const SizedBox.shrink();
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: widget.visible ? 1 : 0,
        duration: const Duration(milliseconds: 200),
        onEnd: () {
          if (!widget.visible) setState(() => _gone = true);
        },
        // The bones are translucent in places, so the map needs a cover.
        child: ColoredBox(
          color: Theme.of(context).colorScheme.surface,
          child: const RepaintBoundary(
            child: Skeletonizer.zone(
              child: Bone(width: double.infinity, height: double.infinity),
            ),
          ),
        ),
      ),
    );
  }
}
