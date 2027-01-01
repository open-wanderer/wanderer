import 'package:flutter/foundation.dart';
import 'package:geobase/geobase.dart' show Geographic;
import 'package:wanderer/util/route/off_route_detector.dart';

/// Decides when to alert the user that they have left the trail: once per
/// departure, never while paused, and not after they have arrived.
class OffRouteAlert {
  OffRouteAlert({
    required List<Geographic> trail,
    required this.isEnabled,
    required this.onLeft,
    required this.onReturned,
  }) : _detector = OffRouteDetector(trail);

  final OffRouteDetector _detector;

  /// Asked once per departure.
  final bool Function() isEnabled;

  final void Function(double distanceMeters) onLeft;

  /// Also called when the alert ends for another reason, see [stop].
  final VoidCallback onReturned;

  /// Distance to the trail while the alert is active, null otherwise.
  ValueListenable<double?> get distanceMeters => _distanceMeters;
  final _distanceMeters = ValueNotifier<double?>(null);

  /// Whether the user has reached the trail and not left it since, even with the
  /// alert switched off.
  bool get isOnTrail => _detector.hasReachedTrail && !_detector.isOffRoute;

  bool _stopped = false;

  void onPosition(
    Geographic pos, {
    double? accuracy,
    required bool paused,
    required DateTime at,
  }) {
    if (_stopped) return;
    if (paused) {
      _detector.forgetPending();
      return;
    }

    final wasOffRoute = _detector.isOffRoute;
    _detector.addPosition(pos, accuracy: accuracy, at: at);
    final isOffRoute = _detector.isOffRoute;

    if (isOffRoute && !wasOffRoute && isEnabled()) {
      _distanceMeters.value = _detector.distanceMeters;
      onLeft(_detector.distanceMeters);
    } else if (_distanceMeters.value != null) {
      if (isOffRoute) {
        _distanceMeters.value = _detector.distanceMeters;
      } else {
        _clear();
      }
    }
  }

  /// Ends the alert for good, once the user has arrived.
  void stop() {
    _stopped = true;
    if (_distanceMeters.value != null) _clear();
  }

  void _clear() {
    _distanceMeters.value = null;
    onReturned();
  }

  void dispose() => _distanceMeters.dispose();
}
