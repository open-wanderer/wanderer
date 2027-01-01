import 'dart:math' as math;

import 'package:maplibre/maplibre.dart';

/// Result of matching a single GPS fix against the route polyline.
class MapMatchResult {
  const MapMatchResult({
    required this.alongTrackMeters,
    required this.shapeIndex,
    this.restarted = false,
  });

  /// Whether the matcher took back where it had placed the user, who is only
  /// now beginning the route, see [RouteMapMatcher._startsOver].
  final bool restarted;

  /// Committed along-track distance (metres) from the route start to the
  /// matched position.
  final double alongTrackMeters;

  /// Index of the shape segment (`shape[shapeIndex]` → `shape[shapeIndex+1]`)
  /// the matched position falls on.
  final int shapeIndex;
}

/// A single hypothesis in the Viterbi trellis: a candidate position along the
/// route, together with its cumulative log-probability score.
class _Hypothesis {
  const _Hypothesis({
    required this.segmentIndex,
    required this.alongTrackMeters,
    required this.score,
  });

  final int segmentIndex;
  final double alongTrackMeters;
  final double score;
}

/// Online (streaming) HMM map-matcher for a single, known route polyline.
///
/// Scores each candidate position by how well it fits the GPS fix (emission:
/// cross-track distance, optional heading agreement) and by how well the
/// along-route distance to it matches the ground distance actually travelled
/// since the last fix (transition), then keeps the best-scoring chain of
/// candidates (Viterbi) rather than deciding each fix in isolation. This is
/// what lets a self-intersecting route (hairpin, switchback, out-and-back)
/// resist snapping onto a spatially-close point that's actually far away
/// along the route: that jump has good emission but bad transition, so it
/// loses to the coherent nearby chain.
///
/// Once the fixes stay off the current leg for a while
/// ([offRouteTriggerFixes]), the user has left the route. Their position is
/// then held where they left it, and the whole rest of the route is searched
/// for the place where they come back, see [_rejoin].
///
/// The *reported* along-track distance is a separately gated "commit" on top
/// of that internal beam (see [commitConfirmFixes]): a route can contain a
/// self-similar spur narrower than the search window (two legs occupying
/// near-identical coordinates but only a couple hundred metres apart
/// along-track — the same ambiguity a hairpin has, just too wide for a
/// single fix's cross-track/heading signal to resolve on its own, especially
/// under a bike's wider cornering). Letting the top hypothesis flip legs
/// silently would report a route as finished mid-ride. Instead, a forward
/// jump larger than plausible ground movement must keep winning for several
/// consecutive fixes before it's trusted.
///
/// On a round trip the end lies where the user starts. Its last metres are
/// therefore left out until the user has followed a good part of the route, see
/// [_covered].
class RouteMapMatcher {
  RouteMapMatcher({
    required this._shape,
    required List<double> shapeCumulativeMeters,
    double? initialAlongTrackMeters,
    this._covered = false,
    this.accuracyFloorMeters = 8.0,
    this.transitionSigmaMeters = 12.0,
    this.headingSigmaDegrees = 35.0,
    this.topK = 3,
    this.coldStartLookAheadMeters = 1000.0,
    this.warmWindowFactor = 6.0,
    this.warmWindowFloorMeters = 20.0,
    this.warmWindowCapMeters = 150.0,
    this.warmWindowCapSpeedCoeff = 20.0,
    this.backMarginMeters = 15.0,
    this.movingSpeedThresholdMetersPerSecond = 0.3,
    this.offRouteCrossTrackThresholdMeters = 40.0,
    this.crossTrackSpeedCoeff = 3.0,
    this.offRouteTriggerFixes = 3,
    this.rejoinMeters = 40.0,
    this.commitConfirmFixes = 3,
  }) : _cumulative = shapeCumulativeMeters {
    if (initialAlongTrackMeters != null && _shape.length >= 2) {
      final seededIndex = _shapeIndexForAlongTrack(initialAlongTrackMeters);
      _hypotheses = [
        _Hypothesis(
          segmentIndex: seededIndex,
          alongTrackMeters: initialAlongTrackMeters,
          score: 0,
        ),
      ];
      _committedAtd = initialAlongTrackMeters;
      _committedSegmentIndex = seededIndex;
      _confirmedAtd = initialAlongTrackMeters;
    }
  }

  final List<Geographic> _shape;
  final List<double> _cumulative;

  /// Floor applied to GPS `accuracy` when deriving the emission sigma.
  final double accuracyFloorMeters;

  /// Sigma (metres) for the transition term's Gaussian on
  /// `|alongTrackDelta − measuredGroundDistance|`.
  final double transitionSigmaMeters;

  /// Sigma (degrees) for the optional heading-agreement emission term.
  final double headingSigmaDegrees;

  /// Number of hypotheses retained after each update (Viterbi beam width).
  final int topK;

  /// Search window (metres, from the route start) used only for the first
  /// fix of a session, when there's no prior position to measure movement
  /// from. See also [_preferStart].
  final double coldStartLookAheadMeters;

  /// Warm-update forward search window = `max(warmWindowFloorMeters,
  /// groundDistance * warmWindowFactor)`, capped at the speed-adjusted
  /// [warmWindowCapMeters] (see [warmWindowCapSpeedCoeff]). Bounding
  /// candidate generation by plausible travel distance is what keeps a
  /// hairpin's far leg out of consideration in the first place.
  final double warmWindowFactor;
  final double warmWindowFloorMeters;
  final double warmWindowCapMeters;

  /// Added to [warmWindowCapMeters] per m/s of GPS `speed`. At walking pace
  /// this is negligible; at biking pace it keeps normal-window tracking
  /// (which along-track-gates candidates) covering enough ground that
  /// the search of [_rejoin] is rarely needed at all.
  final double warmWindowCapSpeedCoeff;

  /// How far behind a hypothesis a candidate may fall and still be
  /// considered, tolerating GPS jitter before the transition term rejects it.
  final double backMarginMeters;

  /// GPS speed below which heading is ignored for emission (compass drift
  /// dominates at rest).
  final double movingSpeedThresholdMetersPerSecond;

  /// Cross-track distance beyond which the normal window is considered to
  /// have no plausible match.
  final double offRouteCrossTrackThresholdMeters;

  /// Added to [offRouteCrossTrackThresholdMeters] per m/s of GPS `speed`. A
  /// bike's wider cornering radius and larger in-motion GPS error push
  /// cross-track past a walking-tuned threshold on ordinary curves, not just
  /// genuine excursions.
  final double crossTrackSpeedCoeff;

  /// Consecutive off-route fixes after which the user counts as having left the
  /// route. A single wide-cornered or noisy fix is not enough.
  final int offRouteTriggerFixes;

  /// How far the user has to follow the route before a place on it counts as
  /// theirs, see [_rejoin].
  final double rejoinMeters;

  /// Consecutive fixes a forward jump larger than plausible ground movement
  /// must keep winning before [update] reports it — see the class doc. `1`
  /// reproduces committing on the first fix (no gating).
  final int commitConfirmFixes;

  List<_Hypothesis> _hypotheses = const [];
  Geographic? _lastPos;
  int _consecutiveOffRoute = 0;

  /// The along-track distance actually reported by [update]. May lag behind
  /// the beam's current best hypothesis while a large forward jump awaits
  /// confirmation — see [commitConfirmFixes].
  double _committedAtd = 0.0;
  int _committedSegmentIndex = 0;

  /// The not-yet-confirmed jump candidate and how many consecutive fixes
  /// it has kept winning. Reset whenever the leading hypothesis changes or
  /// a jump is confirmed.
  double? _pendingJumpAtd;
  int _pendingJumpFixes = 0;

  /// Up to where the user has really followed the route; null before they have
  /// done so for [rejoinMeters]. They can come back anywhere after it.
  double? _confirmedAtd;

  /// Where they began to follow the route, until that is confirmed.
  double? _followingFrom;

  /// Places where the user may be back on the route.
  List<_Rejoin> _rejoins = const [];

  /// Consecutive fixes near the end of the route while off the route.
  int _fixesAtEnd = 0;

  double get _totalLength => _cumulative.isEmpty ? 0.0 : _cumulative.last;

  /// Whether the route ends about where it starts.
  late final bool _isRoundTrip =
      _shape.length >= 2 &&
      SphericalGreatCircle(_shape.first).distanceTo(_shape.last) <= 100;

  /// How much of a round trip the user has to follow before its end counts:
  /// more than the way from a nearby car park along the last leg.
  late final double _coverMeters = math.min(1000, _totalLength / 4);

  /// How much of the end of a round trip is left out until then.
  late final double _closingMeters = math.min(100, _totalLength / 5);

  /// Whether the user has followed enough of the route for its end to count.
  bool _covered;
  double _followedMeters = 0;

  /// Feeds one GPS fix into the matcher and returns the newly committed
  /// match. [heading]/[headingAccuracy]/[speed]/[accuracy] are all optional;
  /// omitting them degrades to emission-by-cross-track-only, and disables
  /// the speed-adaptive widening described on [warmWindowCapSpeedCoeff] and
  /// [crossTrackSpeedCoeff].
  MapMatchResult update({
    required Geographic pos,
    double? heading,
    double? headingAccuracy,
    double? speed,
    double? accuracy,
  }) {
    if (_shape.length < 2 || _cumulative.isEmpty) {
      return const MapMatchResult(alongTrackMeters: 0, shapeIndex: 0);
    }

    final startsOver = _startsOver(pos);
    if (startsOver) {
      _followedMeters = 0;
      _confirmedAtd = null;
    }
    // Someone who has not followed the route yet is still on the way to it, so
    // coming close to it is a new beginning.
    final restarted =
        startsOver || (_hasLeft && _confirmedAtd == null && _startInReach(pos));
    if (restarted) {
      _hypotheses = const [];
      _followingFrom = null;
      _clearRejoins();
    }
    final previousAtd = _committedAtd;
    final isFirstFix = _lastPos == null || restarted;
    final groundDistance = isFirstFix
        ? 0.0
        : SphericalGreatCircle(_lastPos!).distanceTo(pos);
    _lastPos = pos;

    final sources = _hypotheses.isEmpty
        ? const [_Hypothesis(segmentIndex: 0, alongTrackMeters: 0, score: 0)]
        : _hypotheses;

    final baseAtd = sources.map((h) => h.alongTrackMeters).reduce(math.min);
    final maxSourceAtd = sources
        .map((h) => h.alongTrackMeters)
        .reduce(math.max);

    final effSpeed = math.max(0.0, speed ?? 0.0);
    final effectiveWarmWindowCap =
        warmWindowCapMeters + warmWindowCapSpeedCoeff * effSpeed;
    final effectiveOffRouteThreshold =
        offRouteCrossTrackThresholdMeters + crossTrackSpeedCoeff * effSpeed;
    final plausibleStep = math.max(
      warmWindowFloorMeters,
      groundDistance * warmWindowFactor,
    );

    final Map<int, _Candidate> candidatesBysegment;

    if (isFirstFix) {
      _consecutiveOffRoute = 0;
      final candidates = _candidatesInWindow(
        pos,
        math.max(0.0, baseAtd),
        math.min(_totalLength, baseAtd + coldStartLookAheadMeters),
      );
      candidatesBysegment = {
        for (final c in _preferStart(candidates)) c.segmentIndex: c,
      };
    } else {
      final normalWindow = (groundDistance * warmWindowFactor).clamp(
        warmWindowFloorMeters,
        effectiveWarmWindowCap,
      );
      final normalMin = math.max(0.0, baseAtd - backMarginMeters);
      final normalMax = math.min(_totalLength, maxSourceAtd + normalWindow);
      final normalCandidates = _candidatesInWindow(pos, normalMin, normalMax);

      final bestNormalCrossTrack = normalCandidates.isEmpty
          ? double.infinity
          : normalCandidates.map((c) => c.crossTrackMeters).reduce(math.min);

      candidatesBysegment = {
        for (final c in normalCandidates) c.segmentIndex: c,
      };

      final isOffRoute = bestNormalCrossTrack > effectiveOffRouteThreshold;
      _consecutiveOffRoute = isOffRoute ? _consecutiveOffRoute + 1 : 0;

      if (_hasLeft) {
        final before = _committedAtd;
        _rejoin(pos, groundDistance, effectiveOffRouteThreshold);
        return MapMatchResult(
          alongTrackMeters: _committedAtd,
          shapeIndex: _committedSegmentIndex,
          restarted: _committedAtd < before - backMarginMeters,
        );
      }
      if (!isOffRoute) _clearRejoins();
    }

    final candidates = candidatesBysegment.values;

    final sigmaZ = math.max(
      accuracyFloorMeters,
      accuracy ?? accuracyFloorMeters,
    );
    final useHeading =
        heading != null &&
        (headingAccuracy == null || headingAccuracy <= 60) &&
        (speed == null || speed >= movingSpeedThresholdMetersPerSecond);

    var scored = <_Hypothesis>[];
    for (final c in candidates) {
      final emission =
          _logGaussian(c.crossTrackMeters, sigmaZ) +
          (useHeading
              ? _logGaussian(
                  _angularDiff(c.bearingDegrees, heading),
                  headingSigmaDegrees,
                )
              : 0.0);

      double best = double.negativeInfinity;
      if (isFirstFix) {
        // No transition term exists yet to break emission ties, and a
        // self-overlapping route (e.g. starting near an out-and-back's own
        // endpoint) can tie *every* candidate in the cold-start window at
        // zero cross-track. This nudge is far too small to affect any real
        // emission gap — it only makes that tie resolve deterministically
        // toward the candidate nearest the caller-supplied start, instead of
        // an implementation-defined sort outcome that could land anywhere
        // in the window.
        best = -1e-6 * (c.alongTrackMeters - baseAtd).abs();
      } else {
        for (final source in sources) {
          final delta = c.alongTrackMeters - source.alongTrackMeters;
          if (delta < -backMarginMeters) continue;
          final mismatch = (delta - groundDistance).abs();
          final transition = _logGaussian(mismatch, transitionSigmaMeters);
          final candidateScore = source.score + transition;
          if (candidateScore > best) best = candidateScore;
        }
      }
      if (best == double.negativeInfinity) continue;

      scored.add(
        _Hypothesis(
          segmentIndex: c.segmentIndex,
          alongTrackMeters: c.alongTrackMeters,
          score: best + emission,
        ),
      );
    }

    if (scored.isEmpty) {
      // No candidate fell in any window (e.g. a wild GPS outlier, or the
      // route ended) — hold the previous commit rather than lose state.
      return MapMatchResult(
        alongTrackMeters: _committedAtd,
        shapeIndex: _committedSegmentIndex,
      );
    }

    scored.sort((a, b) => b.score.compareTo(a.score));
    final globalBest = scored.first;

    // Keep whichever hypothesis best explains "I stayed on the leg I was
    // already committed to" alive in the beam, even if topK pruning would
    // otherwise drop it in favour of several higher-scoring candidates on a
    // spatially-close-but-far-along-route leg — that continuation is what
    // [_gateCommit] needs available next fix to eventually reject a false
    // jump once real evidence (fixes staying on the true leg) arrives.
    final continuation = isFirstFix
        ? null
        : _findContinuation(
            scored,
            _committedAtd,
            groundDistance,
            plausibleStep,
          );

    var kept = scored.take(topK).toList(growable: false);
    if (continuation != null &&
        !kept.any(
          (h) =>
              h.segmentIndex == continuation.segmentIndex &&
              h.alongTrackMeters == continuation.alongTrackMeters,
        )) {
      kept = [...kept.take(math.max(0, topK - 1)), continuation];
    }

    final maxScore = kept.map((h) => h.score).reduce(math.max);
    // Rebase against the running best so scores don't drift to large
    // negative magnitudes over a long session; ranking is unaffected.
    _hypotheses = kept
        .map(
          (h) => _Hypothesis(
            segmentIndex: h.segmentIndex,
            alongTrackMeters: h.alongTrackMeters,
            score: h.score - maxScore,
          ),
        )
        .toList(growable: false);

    if (isFirstFix) {
      _committedAtd = globalBest.alongTrackMeters;
      _committedSegmentIndex = globalBest.segmentIndex;
      _pendingJumpAtd = null;
      _pendingJumpFixes = 0;
    } else {
      _gateCommit(globalBest, plausibleStep, groundDistance);
    }

    // An alternative on the first part can also win on its own.
    final tookBack =
        _isRoundTrip &&
        !_covered &&
        previousAtd > _coverMeters &&
        _committedAtd <= _coverMeters &&
        previousAtd - _committedAtd > backMarginMeters;

    if (!isFirstFix) _follow(pos, _committedAtd - previousAtd, groundDistance);
    if (_consecutiveOffRoute == 0) _confirm(pos);

    return MapMatchResult(
      alongTrackMeters: _committedAtd,
      shapeIndex: _committedSegmentIndex,
      restarted: restarted || tookBack,
    );
  }

  /// Adds [advance] to what the user has followed, as far as they really moved
  /// that far, on the route.
  void _follow(Geographic pos, double advance, double groundDistance) {
    if (_covered || !_isRoundTrip) return;
    if (advance > 0 && _distanceToCommitted(pos) > _reachMeters) return;
    _followedMeters = math.max(
      0,
      _followedMeters + math.min(advance, 2 * groundDistance + 10),
    );
    if (_followedMeters >= _coverMeters) _covered = true;
  }

  bool get _hasLeft => _consecutiveOffRoute >= offRouteTriggerFixes;

  void _clearRejoins() {
    _rejoins = const [];
    _fixesAtEnd = 0;
  }

  /// Notes how far the user has followed the route.
  void _confirm(Geographic pos) {
    if (_distanceToCommitted(pos) > _reachMeters) return;
    final from = math.min(_followingFrom ?? _committedAtd, _committedAtd);
    _followingFrom = from;
    if (_committedAtd - from >= rejoinMeters) _confirmedAtd = _committedAtd;
  }

  /// Whether the first part of the route is within reach of [pos]. Its second
  /// half is left out: passing the end is no beginning.
  bool _startInReach(Geographic pos) => _candidatesInWindow(
    pos,
    0,
    math.min(coldStartLookAheadMeters, _totalLength / 2),
  ).any((c) => c.crossTrackMeters <= _reachMeters);

  /// Looks for the place where a user who has left the route comes back to it,
  /// anywhere after the part they have followed.
  ///
  /// Being near the route is not enough: they may only cross it, or walk it the
  /// other way. They have to follow it for [rejoinMeters], which also tells the
  /// two directions of an out-and-back apart. Where several parts fit equally
  /// well, the earliest one counts. The end of the route is different, as there
  /// is nothing left to follow: reaching it is enough.
  void _rejoin(Geographic pos, double groundDistance, double reach) {
    final confirmed = _confirmedAtd;
    final candidates = _candidatesInWindow(
      pos,
      math.max(0.0, (confirmed ?? 0) - backMarginMeters),
      _totalLength,
      maxCrossTrack: reach,
    );

    final rejoins = <_Rejoin>[];
    void add(_Rejoin rejoin) {
      final known = rejoins.any(
        (r) => (r.alongTrackMeters - rejoin.alongTrackMeters).abs() < 1,
      );
      if (!known) rejoins.add(rejoin);
    }

    for (final rejoin in _rejoins) {
      final from = rejoin.alongTrackMeters - backMarginMeters;
      final to = rejoin.alongTrackMeters + 1.5 * groundDistance + 10;
      _Candidate? next;
      for (final c in candidates) {
        if (c.alongTrackMeters < from || c.alongTrackMeters > to) continue;
        if (next == null || c.crossTrackMeters < next.crossTrackMeters) {
          next = c;
        }
      }
      if (next != null) add(rejoin..add(pos, next));
    }
    for (var i = 0; i < candidates.length; i++) {
      final c = candidates[i];
      bool isCloser(int other) =>
          other < 0 ||
          other >= candidates.length ||
          (candidates[other].segmentIndex - c.segmentIndex).abs() != 1 ||
          c.crossTrackMeters <= candidates[other].crossTrackMeters;
      if (isCloser(i - 1) && isCloser(i + 1)) add(_Rejoin()..add(pos, c));
    }
    _rejoins = rejoins;

    if (rejoins.any((r) => r.follows(rejoinMeters))) {
      // An equally good part may be a few metres behind.
      final following = [
        for (final r in rejoins)
          if (r.follows(rejoinMeters) || r.follows(rejoinMeters * 0.6)) r,
      ];
      final closest = following
          .map((r) => r.meanCrossTrackMeters)
          .reduce(math.min);
      final place = following
          .where((r) => r.meanCrossTrackMeters <= closest + 10)
          .reduce((a, b) => a.alongTrackMeters <= b.alongTrackMeters ? a : b);
      _confirmedAtd = place.alongTrackMeters;
      _place(place.alongTrackMeters, place.segmentIndex);
      return;
    }

    final endCounts = confirmed != null && (!_isRoundTrip || _covered);
    final atEnd =
        endCounts &&
        SphericalGreatCircle(_shape.last).distanceTo(pos) <= _reachMeters;
    _fixesAtEnd = atEnd ? _fixesAtEnd + 1 : 0;
    // What they have followed stays as it is, in case they only passed the end.
    if (_fixesAtEnd >= 2) _place(_totalLength, _shape.length - 2);
  }

  /// Continues at [alongTrackMeters].
  void _place(double alongTrackMeters, int segmentIndex) {
    _hypotheses = [
      _Hypothesis(
        segmentIndex: segmentIndex,
        alongTrackMeters: alongTrackMeters,
        score: 0,
      ),
    ];
    _committedAtd = alongTrackMeters;
    _committedSegmentIndex = segmentIndex;
    _pendingJumpAtd = null;
    _pendingJumpFixes = 0;
    _consecutiveOffRoute = 0;
    _followingFrom = null;
    _clearRejoins();
  }

  /// Whether [pos] shows that the user is only now beginning a round trip: they
  /// are on its first part, while the matcher had placed them further along
  /// without them having followed the route there. That happens on the way to
  /// the trailhead beside a later leg, or after an inaccurate first position.
  bool _startsOver(Geographic pos) =>
      _lastPos != null &&
      _isRoundTrip &&
      !_covered &&
      _committedAtd > _coverMeters &&
      _distanceToCommitted(pos) > _reachMeters &&
      _candidatesInWindow(
        pos,
        0,
        _coverMeters,
      ).any((c) => c.crossTrackMeters <= _reachMeters);

  double get _reachMeters => offRouteCrossTrackThresholdMeters;

  double _distanceToCommitted(Geographic pos) {
    final i = _committedSegmentIndex;
    final length = _cumulative[i + 1] - _cumulative[i];
    final point = length <= 0
        ? _shape[i]
        : SphericalGreatCircle(_shape[i]).intermediatePointTo(
            _shape[i + 1],
            fraction: ((_committedAtd - _cumulative[i]) / length).clamp(0, 1),
          );
    return SphericalGreatCircle(point).distanceTo(pos);
  }

  /// Updates [_committedAtd]/[_committedSegmentIndex] from this fix's
  /// leading hypothesis, gating any forward jump larger than [plausibleStep]
  /// behind [commitConfirmFixes] consecutive fixes agreeing on (approximately)
  /// the same jumped-to position — see the class doc for why.
  void _gateCommit(
    _Hypothesis globalBest,
    double plausibleStep,
    double groundDistance,
  ) {
    final advance = globalBest.alongTrackMeters - _committedAtd;

    if (advance <= plausibleStep) {
      _committedAtd = globalBest.alongTrackMeters;
      _committedSegmentIndex = globalBest.segmentIndex;
      _pendingJumpAtd = null;
      _pendingJumpFixes = 0;
      return;
    }

    final sameJump =
        _pendingJumpAtd != null &&
        (globalBest.alongTrackMeters - _pendingJumpAtd!).abs() <= plausibleStep;
    _pendingJumpAtd = globalBest.alongTrackMeters;
    _pendingJumpFixes = sameJump ? _pendingJumpFixes + 1 : 1;

    if (_pendingJumpFixes >= commitConfirmFixes) {
      _committedAtd = globalBest.alongTrackMeters;
      _committedSegmentIndex = globalBest.segmentIndex;
      _pendingJumpAtd = null;
      _pendingJumpFixes = 0;
    } else {
      // Not yet confirmed — coast forward on the current leg by measured
      // ground distance rather than freezing (a real, non-ambiguous advance
      // shouldn't stall) or jumping (an unconfirmed one shouldn't commit).
      _committedAtd = math.min(
        globalBest.alongTrackMeters,
        _committedAtd + groundDistance,
      );
      _committedSegmentIndex = _shapeIndexForAlongTrack(_committedAtd);
    }
  }

  /// Among [scored], the highest-scoring hypothesis that represents staying
  /// on the current leg — its along-track advance from [committedAtd] is at
  /// most a plausible step, so it's excluded from being "the jump" itself.
  _Hypothesis? _findContinuation(
    List<_Hypothesis> scored,
    double committedAtd,
    double groundDistance,
    double plausibleStep,
  ) {
    final target = committedAtd + groundDistance;
    _Hypothesis? bestMatch;
    var bestDistance = double.infinity;
    for (final h in scored) {
      if (h.alongTrackMeters - committedAtd > plausibleStep) {
        continue;
      }
      final d = (h.alongTrackMeters - target).abs();
      if (d < bestDistance) {
        bestDistance = d;
        bestMatch = h;
      }
    }
    return bestMatch;
  }

  /// Keeps a session that begins at the trailhead from beginning at the end of
  /// a round trip, whose last metres lie in the same place: the user would be
  /// told they have arrived before taking a step.
  ///
  /// When the start of the route is within reach, candidates on its second half
  /// are left out.
  List<_Candidate> _preferStart(List<_Candidate> candidates) {
    // A resumed session.
    if (_covered || _hypotheses.isNotEmpty) return candidates;
    final startInReach = candidates.any(
      (c) =>
          c.alongTrackMeters <= offRouteCrossTrackThresholdMeters &&
          c.crossTrackMeters <= offRouteCrossTrackThresholdMeters,
    );
    if (!startInReach) return candidates;
    return [
      for (final c in candidates)
        if (c.alongTrackMeters <= _totalLength / 2) c,
    ];
  }

  int _shapeIndexForAlongTrack(double atd) {
    var idx = _lowerBound(_cumulative, atd);
    if (idx > 0) idx -= 1;
    return idx.clamp(0, _shape.length - 2).toInt();
  }

  /// Finds candidate projections onto every route segment whose along-track
  /// range intersects `[minAtd, maxAtd]`. One candidate per segment (its
  /// perpendicular foot), not a single global nearest — the caller's
  /// emission/transition scoring decides which one wins.
  List<_Candidate> _candidatesInWindow(
    Geographic pos,
    double minAtd,
    double maxAtd, {
    double maxCrossTrack = double.infinity,
  }) {
    var start = _lowerBound(_cumulative, minAtd);
    if (start > 0) start -= 1;
    start = start.clamp(0, _shape.length - 2).toInt();

    final end = _isRoundTrip && !_covered
        ? _totalLength - _closingMeters
        : double.infinity;

    const metersPerDegree = 111320.0;
    final candidates = <_Candidate>[];

    for (var i = start; i < _shape.length - 1; i++) {
      if (_cumulative[i] > maxAtd) break;
      if (_cumulative[i + 1] < minAtd) continue;

      final a = _shape[i];
      final b = _shape[i + 1];

      final midLatRad = ((a.lat + b.lat) / 2.0) * math.pi / 180.0;
      final cosMidLat = math.cos(midLatRad);

      final abX = (b.lon - a.lon) * metersPerDegree * cosMidLat;
      final abY = (b.lat - a.lat) * metersPerDegree;

      final apX = (pos.lon - a.lon) * metersPerDegree * cosMidLat;
      final apY = (pos.lat - a.lat) * metersPerDegree;

      final segLenSq = abX * abX + abY * abY;

      double t;
      if (segLenSq <= 0.0) {
        t = 0.0;
      } else {
        t = (apX * abX + apY * abY) / segLenSq;
        t = t.clamp(0.0, 1.0);
      }

      final footX = apX - t * abX;
      final footY = apY - t * abY;
      final crossTrack = math.sqrt(footX * footX + footY * footY);
      if (crossTrack > maxCrossTrack) continue;

      final segmentMeters = SphericalGreatCircle(a).distanceTo(b);
      final atd = _cumulative[i] + t * segmentMeters;
      if (atd > end) continue;
      final bearing = SphericalGreatCircle(a).initialBearingTo(b);

      candidates.add(
        _Candidate(
          segmentIndex: i,
          alongTrackMeters: atd,
          crossTrackMeters: crossTrack,
          bearingDegrees: bearing,
        ),
      );
    }

    return candidates;
  }

  double _logGaussian(double x, double sigma) {
    final s = sigma <= 0 ? 1e-6 : sigma;
    return -0.5 * (x * x) / (s * s);
  }

  /// Smallest absolute angular difference between two bearings, in
  /// `[0, 180]` degrees.
  double _angularDiff(double a, double b) {
    var d = (a - b) % 360;
    if (d < 0) d += 360;
    if (d > 180) d = 360 - d;
    return d;
  }

  /// Index of the first element in the (ascending, sorted) [list] that is
  /// `>= value`; `list.length` if none.
  int _lowerBound(List<double> list, double value) {
    var lo = 0;
    var hi = list.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (list[mid] < value) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }
}

class _Candidate {
  const _Candidate({
    required this.segmentIndex,
    required this.alongTrackMeters,
    required this.crossTrackMeters,
    required this.bearingDegrees,
  });

  final int segmentIndex;
  final double alongTrackMeters;
  final double crossTrackMeters;
  final double bearingDegrees;
}

/// A part of the route that a user who had left it may be following again.
class _Rejoin {
  final List<(Geographic, _Candidate)> _fixes = [];

  double get alongTrackMeters => _fixes.last.$2.alongTrackMeters;
  int get segmentIndex => _fixes.last.$2.segmentIndex;

  double get meanCrossTrackMeters {
    final last = _fixes.skip(math.max(0, _fixes.length - 3));
    return last.map((f) => f.$2.crossTrackMeters).reduce((a, b) => a + b) /
        last.length;
  }

  void add(Geographic pos, _Candidate candidate) {
    _fixes.add((pos, candidate));
    if (_fixes.length > 200) _fixes.removeAt(0);
  }

  /// Whether the user has followed the route for the last [meters], rather than
  /// crossing it.
  bool follows(double meters) {
    final (pos, _) = _fixes.last;
    for (var i = _fixes.length - 3; i >= 0; i--) {
      final (from, candidate) = _fixes[i];
      final advance = alongTrackMeters - candidate.alongTrackMeters;
      if (advance < meters) continue;
      return advance >= 0.9 * SphericalGreatCircle(from).distanceTo(pos);
    }
    return false;
  }
}
