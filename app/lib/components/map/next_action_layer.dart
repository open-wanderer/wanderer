import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:wanderer/models/navigate_response.dart';
import 'package:wanderer/util/route/maneuver.dart';

/// A round badge at the next maneuver of a navigated route, with the icon the
/// banner shows.
///
/// A turn icon is rotated to the direction the route approaches the turn from,
/// so its stem lies along the path; it keeps that angle on screen when the map
/// rotates. The destination flag and the ferry stay upright.
class NextActionLayer extends StatefulWidget {
  const NextActionLayer({
    super.key,
    required this.response,
    required this.index,
  });

  final NavigateResponse response;

  /// Index into [NavigateResponse.maneuvers].
  final int index;

  @override
  State<NextActionLayer> createState() => _NextActionLayerState();
}

class _NextActionLayerState extends State<NextActionLayer> {
  static const _kBadgeSize = 40.0;

  NextActionBadge? _badge;

  @override
  void initState() {
    super.initState();
    _badge = nextActionBadge(widget.response, widget.index);
  }

  @override
  void didUpdateWidget(NextActionLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.response, widget.response) ||
        oldWidget.index != widget.index) {
      _badge = nextActionBadge(widget.response, widget.index);
    }
  }

  @override
  Widget build(BuildContext context) {
    final badge = _badge;
    if (badge == null) {
      return const ml.WidgetLayer(markers: []);
    }
    final colors = Theme.of(context).colorScheme;
    final bearing = badge.bearing;

    Widget child = Container(
      width: _kBadgeSize,
      height: _kBadgeSize,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: colors.surface,
        border: Border.all(color: colors.onSurface, width: 2),
      ),
      child: Icon(badge.icon, color: colors.onSurface, size: 24),
    );
    if (bearing != null) {
      child = Transform.rotate(angle: bearing * math.pi / 180, child: child);
    }

    return ml.WidgetLayer(
      markers: [
        ml.Marker(
          point: badge.point,
          size: const Size.square(_kBadgeSize),
          // The marker is turned against the map's rotation, so the badge's
          // own angle ends up relative to the route on screen.
          rotate: bearing != null,
          child: child,
        ),
      ],
    );
  }
}
