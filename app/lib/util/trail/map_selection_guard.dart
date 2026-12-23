import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wanderer/models/global_search_models.dart';

/// Decides when a map drops its selected trail after the refresh signal
/// searched the last bounds again.
///
/// Only the answer to that search counts. Panning away from the selected trail
/// also leaves it out of a later answer, and the selection stays then.
class MapSelectionGuard {
  bool _armed = false;

  /// Call when the refresh signal fires and a trail is selected.
  void arm() => _armed = true;

  /// Whether the selection [selectedId] has to go, given the latest state of
  /// the map's trail search. Pass every state the search goes through; only the
  /// first settled one after [arm] decides. A failed search keeps the
  /// selection.
  bool dropsSelection(
    AsyncValue<List<TrailSearchResult>> next,
    String? selectedId,
  ) {
    if (!_armed || next.isLoading) return false;
    _armed = false;
    if (next.hasError || selectedId == null) return false;
    return !(next.value ?? const []).any((trail) => trail.id == selectedId);
  }
}
