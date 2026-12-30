import 'dart:math' as math;

import 'package:geobase/geobase.dart' show Geographic, SphericalGreatCircle;

/// A change between moving and resting, reported by [RestDetector].
class RestChange {
  const RestChange.started(this.at) : resting = true, positionsMissing = false;

  const RestChange.ended(this.at, {this.positionsMissing = false})
    : resting = false;

  final bool resting;

  /// When the change took effect. A rest can be noticed late, because iOS may
  /// suspend the app while nothing moves, so this can lie in the past.
  final DateTime at;

  /// Only for an ended rest: the user turned up so far away that they must
  /// have kept walking. There was no rest, only no GPS (a tunnel, a gorge).
  final bool positionsMissing;
}

/// Decides whether the user is resting, from the positions the app receives.
///
/// The app does this itself because tracelet turns GPS off for as long as its
/// own motion detection reports a rest, and then notices too late, or not at
/// all, that the user walks on. See `_motionConfig` in
/// `tracelet_position_source.dart`.
///
/// tracelet applies a distance filter, so somebody standing still produces no
/// positions at all. Silence therefore counts as standing still, and [check]
/// has to be called at [deadline] when no position arrives.
///
/// Holds no clock or timer, so recorded positions can be replayed through it.
class RestDetector {
  RestDetector(this.onChange);

  final void Function(RestChange change) onChange;

  /// Entering and leaving "moving" use different speeds, so that a slow walk
  /// around one threshold does not flap between the two states.
  static const _walkingSpeed = 0.4; // m/s
  static const _standingSpeed = 0.26; // m/s

  /// How long no movement may be seen before it counts as a rest.
  static const restDelay = Duration(seconds: 10);

  /// A rest ends only once the user is this far from where it began. GPS noise
  /// on a still phone regularly reports walking speed, but stays close by.
  static const _leaveDistance = 10.0; // m

  /// Catches a still phone whose GPS noise keeps reporting speed: somebody
  /// walking gets [_leaveDistance] away well within this time.
  static const _noProgressDelay = Duration(seconds: 30);

  /// Rests end after [_leaveDistance] or slightly more. Turning up further
  /// away than this means positions were missing in between.
  static const _missingDistance = 40.0; // m

  /// The last position that showed movement, and its time.
  Geographic? _movedPoint;
  DateTime? _movedAt;

  /// The last position [_leaveDistance] away from the one before, and its time.
  Geographic? _progressPoint;
  DateTime? _progressAt;

  bool _resting = false;
  bool get resting => _resting;

  /// When a rest begins if no further position arrives. Null while resting and
  /// before the first position.
  DateTime? get deadline {
    if (_resting || _movedAt == null) return null;
    final still = _movedAt!.add(restDelay);
    final noProgress = _progressAt!.add(_noProgressDelay);
    return still.isBefore(noProgress) ? still : noProgress;
  }

  /// Starts a rest if [deadline] has passed at [now].
  void check(DateTime now) {
    final due = deadline;
    if (due == null || now.isBefore(due)) return;
    _resting = true;
    onChange(RestChange.started(due));
  }

  /// Takes in a position. When it ends a rest, [onChange] runs before this
  /// returns, so the position itself already belongs to the walk.
  void addPosition({
    required double latitude,
    required double longitude,
    required double speed,
    required double accuracy,
    required DateTime at,
  }) {
    final here = Geographic(lat: latitude, lon: longitude);
    if (_movedPoint == null) {
      _movedPoint = _progressPoint = here;
      _movedAt = _progressAt = at;
      return;
    }

    final distance = SphericalGreatCircle(_movedPoint!).distanceTo(here);
    final seconds = at.difference(_movedAt!).inMilliseconds / 1000;
    final averageSpeed = seconds > 0 ? distance / seconds : 0.0;
    // NaN and the platforms' negative "unknown" both fail these comparisons,
    // which leaves the distance to decide.
    final leaveDistance = accuracy.isFinite
        ? math.max(_leaveDistance, accuracy)
        : _leaveDistance;

    // A timer may not have run since the last position.
    if (!(distance >= leaveDistance && averageSpeed >= _walkingSpeed)) {
      check(at);
    }

    if (_resting) {
      final left =
          distance >= 2 * leaveDistance ||
          (distance >= leaveDistance && speed >= _walkingSpeed);
      if (!left) return;
      _resting = false;
      _moved(here, at);
      _progressPoint = here;
      _progressAt = at;
      onChange(
        RestChange.ended(
          at,
          positionsMissing:
              distance >= math.max(_missingDistance, 2 * leaveDistance) &&
              averageSpeed >= _walkingSpeed,
        ),
      );
      return;
    }

    if (speed >= _standingSpeed ||
        (distance >= leaveDistance && averageSpeed >= _standingSpeed)) {
      _moved(here, at);
    }
    if (SphericalGreatCircle(_progressPoint!).distanceTo(here) >=
        _leaveDistance) {
      _progressPoint = here;
      _progressAt = at;
    }
  }

  void _moved(Geographic here, DateTime at) {
    _movedPoint = here;
    _movedAt = at;
  }
}
