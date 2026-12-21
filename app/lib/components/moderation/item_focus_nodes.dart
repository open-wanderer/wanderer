import 'package:flutter/widgets.dart';

/// One focus node per item of a list, kept while the item is listed.
///
/// A node of an item that left the list is disposed after the frame that
/// removed its widget, never before, so no mounted widget holds a disposed
/// node. Call [dispose] from the owning state.
class ItemFocusNodes {
  final _nodes = <String, FocusNode>{};
  Set<String> _listed = const {};
  bool _sweepScheduled = false;
  bool _disposed = false;

  /// The ids that currently have a node, for tests.
  Set<String> get ids => _nodes.keys.toSet();

  /// The node of the item [id], created on first use.
  FocusNode of(String id) =>
      _nodes.putIfAbsent(id, () => FocusNode(debugLabel: 'item $id'));

  /// Records which items are listed now. Nodes of other items are disposed
  /// once the frame is done.
  void keepOnly(Iterable<String> ids) {
    _listed = ids.toSet();
    if (_sweepScheduled || _nodes.keys.every(_listed.contains)) return;
    _sweepScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _sweepScheduled = false;
      if (_disposed) return;
      final stale = _nodes.keys.where((id) => !_listed.contains(id)).toList();
      for (final id in stale) {
        _nodes.remove(id)!.dispose();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void dispose() {
    _disposed = true;
    for (final node in _nodes.values) {
      node.dispose();
    }
    _nodes.clear();
  }
}

/// Which item takes focus after the item at [origin] of [before] left the
/// list, leaving [after]. Returns the id of the first item at the place of the
/// removed one that has a trigger, else the nearest earlier one, else null:
/// the caller then focuses something that is always there, like the tab bar.
String? focusTargetAfterRemoval(
  List<String> before,
  int origin,
  List<String> after, {
  required bool Function(String id) hasTrigger,
}) {
  final remaining = after.toSet();
  final position = before.take(origin).where(remaining.contains).length;
  for (var i = position; i < after.length; i++) {
    if (hasTrigger(after[i])) return after[i];
  }
  for (var i = position - 1; i >= 0; i--) {
    if (hasTrigger(after[i])) return after[i];
  }
  return null;
}

/// Moves focus to the node [pick] returns after the next frame, once the list
/// has been rebuilt without the removed items. A node that is not attached to
/// a widget is skipped.
void focusAfterFrame(FocusNode? Function() pick) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final node = pick();
    if (node != null && node.context != null) node.requestFocus();
  });
  WidgetsBinding.instance.ensureVisualUpdate();
}
