import 'dart:math' as math;

import 'package:geobase/geobase.dart' show Geographic;

/// Tells whether the user has left the trail they are navigating along.
///
/// Measures the distance to the trail as a whole, not to the section the user
/// should be on. `TrackPositionMatcher` is no substitute: it also reports "no
/// position" while it is unsure which section applies, and a shortcut to a
/// later section is not leaving the trail.
///
/// Holds no clock, so positions can be replayed through it.
class OffRouteDetector {
  /// [trail] needs at least two points.
  OffRouteDetector(List<Geographic> trail)
    : assert(trail.length >= 2),
      _trail = trail;

  final List<Geographic> _trail;

  /// Off the trail is anything further away than this plus the uncertainty of
  /// the position. Trails are often drawn a little beside the real path.
  static const _leaveMeters = 40.0;

  /// Smaller than [_leaveMeters], so that walking along the limit does not
  /// flip back and forth.
  static const _returnMeters = 30.0;

  static const _leaveFixes = 3;
  static const _leaveDuration = Duration(seconds: 10);
  static const _returnFixes = 2;

  /// Positions less certain than this say nothing about leaving a trail.
  static const _maxAccuracyMeters = 50.0;

  /// How many segments around the last nearest one are searched before the
  /// whole trail is. On the trail this is all a position costs.
  static const _nearbySegments = 25;

  /// Set once the user has been on the trail; the way to it is not off-route.
  bool get hasReachedTrail => _reachedTrail;
  bool _reachedTrail = false;

  bool _offRoute = false;
  bool get isOffRoute => _offRoute;

  /// Distance to the trail at the last usable position.
  double get distanceMeters => _distance;
  double _distance = 0;

  int _nearestSegment = 0;

  /// Positions in a row that speak for changing the current state.
  int _pending = 0;
  DateTime? _pendingSince;

  /// Starts counting anew, for when positions were left out in between.
  void forgetPending() {
    _pending = 0;
    _pendingSince = null;
  }

  void addPosition(Geographic pos, {double? accuracy, required DateTime at}) {
    final uncertainty = accuracy == null || !accuracy.isFinite || accuracy < 0
        ? 0.0
        : accuracy;
    if (uncertainty > _maxAccuracyMeters) return;

    _distance = _distanceToTrail(pos);

    if (!_reachedTrail) {
      _reachedTrail = _distance <= _leaveMeters;
      return;
    }

    final speaksForChange = _offRoute
        ? _distance <= _returnMeters
        : _distance > _leaveMeters + uncertainty;
    if (!speaksForChange) {
      forgetPending();
      return;
    }
    _pending++;
    final since = _pendingSince ??= at;
    final confirmed = _offRoute
        ? _pending >= _returnFixes
        : _pending >= _leaveFixes && at.difference(since) >= _leaveDuration;
    if (confirmed) {
      _offRoute = !_offRoute;
      forgetPending();
    }
  }

  double _distanceToTrail(Geographic pos) {
    final nearby = _search(
      pos,
      math.max(0, _nearestSegment - _nearbySegments),
      math.min(_trail.length - 1, _nearestSegment + _nearbySegments + 1),
    );
    if (nearby <= _returnMeters) return nearby;
    return _search(pos, 0, _trail.length - 1);
  }

  /// Shortest distance from [pos] to the segments [from] until [to], and
  /// remembers which one it was.
  ///
  /// Works on a flat projection around [pos]. It is only exact close by, which
  /// is where the decision is made.
  double _search(Geographic pos, int from, int to) {
    const metersPerDegree = 111195.0;
    final lonScale = metersPerDegree * math.cos(pos.lat * math.pi / 180);

    var best = double.infinity;
    var ax = (_trail[from].lon - pos.lon) * lonScale;
    var ay = (_trail[from].lat - pos.lat) * metersPerDegree;
    for (var i = from; i < to; i++) {
      final bx = (_trail[i + 1].lon - pos.lon) * lonScale;
      final by = (_trail[i + 1].lat - pos.lat) * metersPerDegree;
      final dx = bx - ax;
      final dy = by - ay;
      final lengthSquared = dx * dx + dy * dy;
      final t = lengthSquared == 0
          ? 0.0
          : (-(ax * dx + ay * dy) / lengthSquared).clamp(0.0, 1.0);
      final x = ax + t * dx;
      final y = ay + t * dy;
      final squared = x * x + y * y;
      if (squared < best) {
        best = squared;
        _nearestSegment = i;
      }
      ax = bx;
      ay = by;
    }
    return math.sqrt(best);
  }
}
