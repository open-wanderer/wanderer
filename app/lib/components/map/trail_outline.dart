import 'package:flutter/foundation.dart';
import 'package:gpx/gpx.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:wanderer/components/map/trail_layer.dart';
import 'package:wanderer/models/trail.dart';

/// Owns the line of a trail's track on the map's current style.
///
/// What should be drawn depends on three things that change on their own
/// schedule: the style (every theme switch brings a new one that has lost all
/// added layers), the trail (it can arrive after the style, and an edit brings
/// a new track), and whether the user shows or hides the line. Each change
/// queues one step; a step compares what is wanted when it runs with what is
/// on the style and adds, replaces or removes the line, so rapid changes end in
/// the state of the last one and two steps never touch the style at once.
class TrailOutline {
  TrailOutline({TrailLayer layer = const TrailLayer()}) : _layer = layer;

  final TrailLayer _layer;

  ml.StyleController? _style;
  String? _belowLayerId;
  Trail? _trail;
  bool _visible = true;

  /// The track whose line is on [_style], compared by identity: an edit
  /// produces a new [Gpx], other changes to the trail keep the same one.
  ///
  /// Always set before the style call it describes, never after the await: a
  /// style attached in the meantime resets it, and the step that was already
  /// running must not undo that.
  Gpx? _drawn;

  Future<void> _queue = Future<void>.value();

  /// Forgets the style: a style load drops every added layer, so nothing is
  /// on the next one.
  void detach() {
    _style = null;
    _drawn = null;
  }

  /// Binds the style the line is drawn on. With [belowLayerId] the line goes
  /// directly beneath that layer, which must exist on [style].
  void attach(ml.StyleController style, {String? belowLayerId}) {
    _style = style;
    _belowLayerId = belowLayerId;
    _drawn = null;
    _enqueue();
  }

  /// Draws [trail]'s track in place of the current one. A trail without a track
  /// removes the line.
  void setTrail(Trail trail) {
    _trail = trail;
    _enqueue();
  }

  void setVisible(bool visible) {
    _visible = visible;
    _enqueue();
  }

  Gpx? get _wanted => _visible ? _trail?.expand?.gpx : null;

  void _enqueue() {
    _queue = _queue.then((_) async {
      try {
        await _apply();
      } catch (e) {
        debugPrint('TrailOutline: failed to update the trail line — $e');
      }
    });
  }

  Future<void> _apply() async {
    final drawnStyle = _style;
    if (drawnStyle == null || identical(_wanted, _drawn)) return;
    if (_drawn != null) {
      _drawn = null;
      await _layer.remove(drawnStyle);
    }

    // Read again: the style and the trail can change while the old line is
    // being removed.
    final style = _style;
    final wanted = _wanted;
    if (style == null || wanted == null) return;
    _drawn = wanted;
    await _layer.add(style, _trail!, belowLayerId: _belowLayerId);
  }
}
