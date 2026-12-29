/// Ids in [all] of trails the signed-in user can't see.
///
/// The server lists the id of every trail in a list, but only expands those
/// the user has access to.
Set<String> hiddenTrailIds(Iterable<String> all, Iterable<String> visible) =>
    all.toSet().difference(visible.toSet());

/// Puts the [hidden] trails back into the edited order of the [visible] ones,
/// so that saving a list does not drop trails its editor can't see.
///
/// Each hidden trail stays behind the trail it followed in [original], or
/// behind the closest earlier one that is still in the list.
List<String> mergeHiddenTrails({
  required List<String> original,
  required Set<String> hidden,
  required List<String> visible,
}) {
  final merged = [...visible];
  for (var i = 0; i < original.length; i++) {
    if (!hidden.contains(original[i])) continue;
    var at = 0;
    for (var j = i - 1; j >= 0; j--) {
      final index = merged.indexOf(original[j]);
      if (index < 0) continue;
      at = index + 1;
      break;
    }
    merged.insert(at, original[i]);
  }
  return merged;
}
