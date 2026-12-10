import 'package:flutter/foundation.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:wanderer/components/map/trail_layer.dart';
import 'package:wanderer/models/trail.dart';

/// Owns whether the planned trail line is on the map's current style.
///
/// Whether the line should be there depends on three things that change on
/// their own schedule: a style is loaded (every theme switch brings a new one
/// that has lost all added layers), the trail has arrived (a resumed session
/// resolves it after the style), and the user shows or hides it. Each change
/// queues one step; a step compares what is wanted when it runs with what is
/// on the style and adds or removes the line, so rapid changes end in the state
/// of the last one and two steps never touch the style at once.
class TrailOutline {
  TrailOutline({TrailLayer layer = const TrailLayer()}) : _layer = layer;

  final TrailLayer _layer;

  ml.StyleController? _style;
  String? _belowLayerId;
  Trail? _trail;
  bool _visible = true;

  /// Whether the line is on [_style]. Set before a step's first await and
  /// never after it: a style attached in the meantime resets it, and the step
  /// that was already running must not undo that.
  bool _added = false;

  Future<void> _queue = Future<void>.value();

  /// Forgets the style: a style load drops every added layer, so nothing is
  /// on the next one.
  void detach() {
    _style = null;
    _added = false;
  }

  /// Binds the style the line is drawn on. With [belowLayerId] the line goes
  /// directly beneath that layer, which must exist on [style].
  void attach(ml.StyleController style, {String? belowLayerId}) {
    _style = style;
    _belowLayerId = belowLayerId;
    _added = false;
    _enqueue();
  }

  void setTrail(Trail trail) {
    _trail = trail;
    _enqueue();
  }

  void setVisible(bool visible) {
    _visible = visible;
    _enqueue();
  }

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
    final style = _style;
    final trail = _trail;
    final wanted = style != null && _visible && trail?.expand?.gpx != null;
    if (wanted == _added) return;
    if (wanted) {
      _added = true;
      await _layer.add(style, trail!, belowLayerId: _belowLayerId);
    } else {
      // Only reachable with a style: detaching and attaching reset `_added`.
      _added = false;
      await _layer.remove(style!);
    }
  }
}
