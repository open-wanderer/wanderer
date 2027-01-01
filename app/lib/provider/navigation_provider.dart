import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:gpx/gpx.dart';
import 'package:maplibre/maplibre.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/models/navigate_response.dart';
import 'package:wanderer/util/gpx/recording_gap.dart';
import 'package:wanderer/util/route/maneuver.dart';
import 'package:wanderer/util/route/map_matcher.dart';

part 'navigation_provider.g.dart';

class NavigationState {
  const NavigationState({
    required this.response,
    required this.currentManeuverIndex,
    required this.nextActionIndex,
    required this.breadcrumb,
    required this.breadcrumbLength,
    this.segmentStarts = const [],
    this.metersToNextAction,
  });

  final NavigateResponse response;

  /// Forward-only, unless the matcher finds that the user is only now beginning
  /// the route, see [MapMatchResult.restarted].
  final int currentManeuverIndex;

  /// The upcoming maneuver the user has to act on, as shown in the banner and
  /// on the map. Forward-only in the same way, and separate from
  /// [currentManeuverIndex], which runs
  /// [Navigation._kManeuverAdvanceThresholdMeters] ahead of the user.
  final int nextActionIndex;

  /// Along-track distance in metres to [nextActionIndex]; null until the
  /// first fix has been matched to the route.
  final double? metersToNextAction;

  /// Session-only; discarded on screen exit (never persisted to disk or GPX).
  ///
  /// A stable unmodifiable VIEW over the notifier's internal grow-in-place
  /// list — the same object across every state emission, so appends are O(1)
  /// instead of an O(n) copy per GPS fix (a multi-hour hike made the old
  /// spread-copy quadratic). Consumers must key change detection on
  /// [breadcrumbLength], never on this list's identity.
  final List<Wpt> breadcrumb;

  /// Change signal for [breadcrumb] — compare this across emissions to detect
  /// appends (the list itself keeps a stable identity by design).
  final int breadcrumbLength;

  /// Indexes into [breadcrumb] that follow an interruption of the recording,
  /// ascending. A new list whenever one is added.
  final List<int> segmentStarts;

  NavigationState copyWith({
    NavigateResponse? response,
    int? currentManeuverIndex,
    int? nextActionIndex,
    double? metersToNextAction,
    List<Wpt>? breadcrumb,
    int? breadcrumbLength,
    List<int>? segmentStarts,
  }) {
    return NavigationState(
      response: response ?? this.response,
      currentManeuverIndex: currentManeuverIndex ?? this.currentManeuverIndex,
      nextActionIndex: nextActionIndex ?? this.nextActionIndex,
      metersToNextAction: metersToNextAction ?? this.metersToNextAction,
      breadcrumb: breadcrumb ?? this.breadcrumb,
      breadcrumbLength: breadcrumbLength ?? this.breadcrumbLength,
      segmentStarts: segmentStarts ?? this.segmentStarts,
    );
  }
}

@riverpod
class Navigation extends _$Navigation {
  static const _kManeuverAdvanceThresholdMeters = 30.0;

  /// How far past a turn the user must be before the next action replaces it,
  /// so that GPS noise at the junction does not switch it early.
  static const _kManeuverPassedMarginMeters = 10.0;

  /// Resolves each GPS fix's position along the route. See [RouteMapMatcher].
  late final RouteMapMatcher _matcher;

  /// Precomputed once in [build]; never recomputed per GPS fix.
  /// `_shapeCumulativeMeters[i]` = total Haversine path length from shape[0] to shape[i].
  late final List<double> _shapeCumulativeMeters;

  /// Precomputed once in [build].
  /// `_maneuverCumulativeMeters[m]` = `_shapeCumulativeMeters[clampedBeginShapeIndex(m)]`.
  late final List<double> _maneuverCumulativeMeters;

  /// Whether the route has any shape at all — precomputed in [build] so
  /// [onPosition] never re-materializes `shapeAsGeographic` (an O(n) list
  /// allocation) per GPS fix just for an emptiness check.
  bool _hasShape = false;

  /// Internal grow-in-place backing list for [NavigationState.breadcrumb] —
  /// appends mutate this list directly; the state only ever exposes one
  /// stable [UnmodifiableListView] over it (see [NavigationState.breadcrumb]).
  List<Wpt> _breadcrumb = [];

  @override
  NavigationState build(
    NavigateResponse response, {
    int? resumeManeuverIndex,
    List<Wpt>? resumeBreadcrumb,
    List<int>? resumeSegmentStarts,
  }) {
    final shape = response.shapeAsGeographic;
    _hasShape = shape.isNotEmpty;

    if (shape.isEmpty) {
      _shapeCumulativeMeters = const [];
      _maneuverCumulativeMeters = const [];
    } else {
      final shapeCumulative = List<double>.filled(shape.length, 0.0);
      for (var i = 1; i < shape.length; i++) {
        final calculator = SphericalGreatCircle(shape[i - 1]);
        double distanceInMeters = calculator.distanceTo(shape[i]);

        shapeCumulative[i] = shapeCumulative[i - 1] + distanceInMeters;
      }
      _shapeCumulativeMeters = shapeCumulative;

      _maneuverCumulativeMeters = response.maneuvers
          .map((m) {
            final clamped = m.beginShapeIndex
                .clamp(0, shape.length - 1)
                .toInt();
            return shapeCumulative[clamped];
          })
          .toList(growable: false);
    }

    var initialManeuverIndex = 0;
    double? seedAlongTrackMeters;
    if (resumeManeuverIndex != null) {
      initialManeuverIndex = resumeManeuverIndex;
      final maneuvers = response.maneuvers;
      // At index 0 the user may not have begun yet, as in a new session.
      if (resumeManeuverIndex > 0 && maneuvers.isNotEmpty && shape.isNotEmpty) {
        final clampedManeuver = resumeManeuverIndex.clamp(
          0,
          maneuvers.length - 1,
        );
        seedAlongTrackMeters = _maneuverCumulativeMeters[clampedManeuver];
      }
    }

    _matcher = RouteMapMatcher(
      shape: shape,
      shapeCumulativeMeters: _shapeCumulativeMeters,
      initialAlongTrackMeters: seedAlongTrackMeters,
      covered: _hasCoveredRoute(resumeManeuverIndex, resumeBreadcrumb),
    );

    // A resumed index can be a turn that is still up to the advance threshold
    // ahead, so it is kept rather than skipped; the first fix corrects it.
    final maneuvers = response.maneuvers;
    final initialNextAction = nextActionIndexFrom(
      maneuvers,
      resumeManeuverIndex == null || maneuvers.isEmpty
          ? 0
          : resumeManeuverIndex.clamp(0, maneuvers.length - 1),
    );

    _breadcrumb = [...?resumeBreadcrumb];
    return NavigationState(
      response: response,
      currentManeuverIndex: initialManeuverIndex,
      nextActionIndex: initialNextAction,
      breadcrumb: UnmodifiableListView(_breadcrumb),
      breadcrumbLength: _breadcrumb.length,
      segmentStarts: resumeSegmentStarts ?? const [],
    );
  }

  /// Whether a resumed session was far enough along for the end of the route to
  /// count, see [RouteMapMatcher]: it had arrived, or the recorded track is at
  /// least half as long as the route.
  bool _hasCoveredRoute(int? maneuverIndex, List<Wpt>? track) {
    if (maneuverIndex == null || _shapeCumulativeMeters.isEmpty) return false;
    if (maneuverIndex >= response.maneuvers.length - 1) return true;
    var meters = 0.0;
    for (var i = 1; i < (track?.length ?? 0); i++) {
      meters += SphericalGreatCircle(
        Geographic(lat: track![i - 1].lat!, lon: track[i - 1].lon!),
      ).distanceTo(Geographic(lat: track[i].lat!, lon: track[i].lon!));
    }
    return meters >= _shapeCumulativeMeters.last / 2;
  }

  /// Feeds a GPS fix into the map matcher and advances
  /// [NavigationState.currentManeuverIndex] as far as the matched along-track
  /// distance warrants, and updates [NavigationState.nextActionIndex] and
  /// [NavigationState.metersToNextAction] from the same position.
  /// [heading]/[headingAccuracy]/[speed]/[accuracy] are optional; passing them
  /// improves the matcher's accuracy.
  ///
  /// [recordBreadcrumb] gates only the breadcrumb append (the data persisted
  /// to disk and exported as the saved trail's GPX) — pass `false` while
  /// navigation is frozen (manually paused or auto-stationary) so paused
  /// intervals are excluded from the saved track. Maneuver-advance detection
  /// below is unrelated bookkeeping and always runs regardless of this flag,
  /// so pausing during turn-by-turn navigation does not stop progress
  /// tracking.
  ///
  /// [mayFollowGap] is for the first position after the app was closed: if the
  /// way to it was not recorded, it starts a new segment.
  ///
  /// Returns whether [NavigationState.currentManeuverIndex] advanced — so the
  /// caller (holding a cached notifier reference) never needs a before/after
  /// pair of provider reads, each of which deep-hashes the family argument's
  /// full route shape.
  bool onPosition(
    Geographic pos, {
    double? heading,
    double? headingAccuracy,
    double? speed,
    double? altitude,
    double? accuracy,
    bool recordBreadcrumb = true,
    bool mayFollowGap = false,
  }) {
    if (recordBreadcrumb) {
      // In-place append + length-only state bump: the view object in
      // `state.breadcrumb` stays identity-stable, listeners key off
      // `breadcrumbLength` (see NavigationState docs).
      final point = Wpt(
        lat: pos.lat,
        lon: pos.lon,
        ele: altitude,
        time: DateTime.now(),
      );
      final afterGap =
          mayFollowGap &&
          _breadcrumb.isNotEmpty &&
          isRecordingGap(_breadcrumb.last, point);
      _breadcrumb.add(point);
      state = state.copyWith(
        breadcrumbLength: _breadcrumb.length,
        segmentStarts: afterGap
            ? [...state.segmentStarts, _breadcrumb.length - 1]
            : null,
      );
    }

    if (!_hasShape || _maneuverCumulativeMeters.isEmpty) return false;

    final result = _matcher.update(
      pos: pos,
      heading: heading,
      headingAccuracy: headingAccuracy,
      speed: speed,
      accuracy: accuracy,
    );
    final atd = result.alongTrackMeters;

    final maneuvers = state.response.maneuvers;
    final current = result.restarted ? 0 : state.currentManeuverIndex;

    // Advance to the highest maneuver reached; break on the first not-yet-reached
    // one so a single fix can skip multiple maneuvers if the user shortcutted.
    var newIndex = current;
    final lastIndex = maneuvers.length - 1;
    for (var i = current + 1; i <= lastIndex; i++) {
      if (_maneuverCumulativeMeters[i] <=
          atd + _kManeuverAdvanceThresholdMeters) {
        newIndex = i;
      } else {
        break;
      }
    }

    // The next action moves on only once the turn is behind the user. A turn
    // right behind another one is passed earlier, so the second is already
    // shown before the first is reached.
    var next = result.restarted
        ? nextActionIndexFrom(maneuvers, 0)
        : state.nextActionIndex;
    while (next < lastIndex) {
      final following = nextActionIndexFrom(maneuvers, next + 1);
      final gap =
          _maneuverCumulativeMeters[following] -
          _maneuverCumulativeMeters[next];
      final margin = math.max(
        0.0,
        math.min(_kManeuverPassedMarginMeters, gap / 2),
      );
      if (atd < _maneuverCumulativeMeters[next] + margin) break;
      next = following;
    }
    // Arrival is announced early, so the destination takes over with it.
    if (newIndex >= lastIndex) next = lastIndex;

    final meters = math.max(0.0, _maneuverCumulativeMeters[next] - atd);

    if (newIndex != state.currentManeuverIndex ||
        next != state.nextActionIndex ||
        meters != state.metersToNextAction) {
      state = state.copyWith(
        currentManeuverIndex: newIndex,
        nextActionIndex: next,
        metersToNextAction: meters,
      );
    }
    return newIndex > current;
  }
}
