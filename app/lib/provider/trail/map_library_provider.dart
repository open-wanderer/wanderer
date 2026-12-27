import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/provider/trail/map_viewport_provider.dart';
import 'package:wanderer/provider/trail/trail_filter_provider.dart';
import 'package:wanderer/provider/trail/trail_library_provider.dart';
import 'package:wanderer/util/map/library_clusters.dart';
import 'package:wanderer/util/trail/filter.dart';

part 'map_library_provider.g.dart';

/// The filtered library, indexed for clustering.
///
/// Rebuilt only when the library or the filter changes; a new viewport only
/// re-queries it (see [mapLibraryView]). The account scope comes from
/// [trailLibraryProvider], which is empty while nobody is signed in; the
/// store is never read here.
@riverpod
LibraryTrailIndex? mapLibraryIndex(Ref ref, String filterId) {
  final library = ref.watch(trailLibraryProvider);
  final filter = ref.watch(trailFilterProvider(filterId)).value;
  final downloadedIds = ref.watch(downloadedTrailIdsProvider);
  if (filter == null) return null;
  return LibraryTrailIndex(
    applyTrailFilter(library, filter, downloadedIds: downloadedIds),
  );
}

/// What the library shows in the area the map currently displays, or null
/// while the area or the filter is not known yet.
@riverpod
LibraryTrailView? mapLibraryView(Ref ref, String filterId) {
  final viewport = ref.watch(mapViewportProvider);
  final index = ref.watch(mapLibraryIndexProvider(filterId));
  if (viewport == null || index == null) return null;
  return index.query(
    west: viewport.bounds.longitudeWest,
    south: viewport.bounds.latitudeSouth,
    east: viewport.bounds.longitudeEast,
    north: viewport.bounds.latitudeNorth,
    zoom: viewport.zoom,
  );
}
