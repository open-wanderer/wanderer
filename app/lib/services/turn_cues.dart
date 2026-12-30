import 'dart:math' as math;

import 'package:geobase/geobase.dart' show Geographic, SphericalGreatCircle;
import 'package:wanderer/models/navigate_response.dart';
import 'package:wanderer/util/route/maneuver.dart';

/// Decides when to announce the next turn: early enough to act on it, but never
/// while paused or away from the trail.
///
/// A turn too close behind another to be announced on its own is announced
/// together with it. In a row of such turns, passing one announces the next two.
///
/// The end of the route is left to `ArrivalAlert`.
class TurnCues {
  TurnCues({
    required NavigateResponse route,
    required int? lastCued,
    required this.isEnabled,
    required this.onCue,
    required this.onPassed,
  }) : _maneuvers = route.maneuvers,
       _lastCued = lastCued ?? -1,
       _lastLeading = lastCued ?? -1 {
    final shape = route.shapeAsGeographic;
    if (shape.isEmpty) return;
    final along = <double>[0];
    for (var i = 1; i < shape.length; i++) {
      along.add(
        along.last + SphericalGreatCircle(shape[i - 1]).distanceTo(shape[i]),
      );
    }
    for (final maneuver in _maneuvers) {
      final i = maneuver.beginShapeIndex.clamp(0, shape.length - 1);
      _turns.add((point: shape[i], along: along[i]));
    }
  }

  /// How long before the turn the cue comes, at the current speed: 25 seconds,
  /// and 5 more because in the background Android reports a position only every
  /// 5 seconds.
  static const _leadSeconds = 30.0;

  /// The least covers a slow or unknown speed.
  static const _minLeadMeters = 40.0;
  static const _maxLeadMeters = 150.0;

  /// A turn is announced on its own if this much time is left once the one
  /// before it is passed. Up to 5 seconds of it go by until the next position.
  static const _aloneSeconds = 15.0;
  static const _passedMeters = 10.0;
  static const _minAloneMeters = 30.0;

  /// How much further away than along the route a turn may seem before the
  /// distance along the route is taken for wrong. Allows for GPS noise.
  static const _toleranceMeters = 30.0;

  final List<NavigateManeuver> _maneuvers;
  final List<({Geographic point, double along})> _turns = [];

  /// Asked when a cue is due.
  final bool Function() isEnabled;

  /// [then] is the turn close behind [maneuver], if there is one, and
  /// [thenMeters] the way from one to the other.
  final void Function(
    NavigateManeuver maneuver,
    double meters,
    NavigateManeuver? then,
    double thenMeters,
  )
  onCue;

  /// Called when the announced turns are behind the user, or no longer apply.
  final void Function() onPassed;

  /// The last maneuver announced, to be kept for a restart; -1 for none.
  int get lastCued => _lastCued;
  int _lastCued;

  /// The last maneuver that came first in a cue.
  int _lastLeading;

  int _previousNext = -1;

  bool _showing = false;

  /// Takes in the state after a position: the [next] maneuver to act on and the
  /// [meters] to it along the route.
  void onPosition(
    Geographic pos, {
    required int next,
    required double? meters,
    required double? speed,
    required bool paused,
    required bool onTrail,
  }) {
    // The user was taken to be further along than they are.
    final wentBack = next < _previousNext;
    _previousNext = next;
    if (_showing && (!onTrail || wentBack || next > _lastCued)) {
      _showing = false;
      onPassed();
    }
    if (wentBack) _lastCued = _lastLeading = next - 1;

    if (paused || !onTrail || meters == null) return;
    if (meters <= 0 && next < _turns.length - 1) {
      // On the turn already: the one after it is what matters now.
      final after = nextActionIndexFrom(_maneuvers, next + 1);
      meters = _turns[after].along - _turns[next].along;
      next = after;
    }
    if (next <= _lastLeading || next >= _turns.length - 1) return;
    if (!isManeuverAction(_maneuvers, next)) return;
    if (meters > _leadMeters(speed)) return;

    // Away from the trail the distance along it stays what it was last. A turn
    // cannot really be further away than the way to it.
    final direct = SphericalGreatCircle(pos).distanceTo(_turns[next].point);
    if (direct > meters + _toleranceMeters) return;

    final after = nextActionIndexFrom(_maneuvers, next + 1);
    final gap = _turns[after].along - _turns[next].along;
    final combined = after < _turns.length - 1 && gap < _aloneMeters(speed);
    final last = combined ? after : next;
    if (last <= _lastCued || !isEnabled()) return;

    _lastCued = last;
    _lastLeading = next;
    _showing = true;
    onCue(_maneuvers[next], meters, combined ? _maneuvers[after] : null, gap);
  }

  static double _leadMeters(double? speed) =>
      (_usable(speed) * _leadSeconds).clamp(_minLeadMeters, _maxLeadMeters);

  static double _aloneMeters(double? speed) =>
      math.max(_minAloneMeters, _passedMeters + _usable(speed) * _aloneSeconds);

  static double _usable(double? speed) =>
      speed != null && speed.isFinite && speed > 0 ? speed : 0;
}
