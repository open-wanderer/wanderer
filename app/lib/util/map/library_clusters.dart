/// Device-side clustering of the trails in the library, in the shape the
/// cluster endpoint of the server answers with.
///
/// Pure Dart on purpose: it knows neither Flutter nor Riverpod, so it is
/// tested without a widget tree.
library;

import 'package:supercluster/supercluster.dart';
import 'package:wanderer/models/trail.dart';

/// What the map shows for one visible area.
class LibraryTrailView {
  const LibraryTrailView({
    required this.featureCollection,
    required this.inView,
  });

  /// GeoJSON `FeatureCollection` for the cluster source and the markers.
  final Map<String, dynamic> featureCollection;

  /// Every trail in the visible area, in the order the index was loaded in.
  final List<Trail> inView;
}

/// The trails of the library, indexed once and queried for every visible
/// area.
///
/// The index options and the feature properties match the server's cluster
/// endpoint, so the cluster layers and the markers cannot tell the two
/// sources apart. The package handles bounds that cross the antimeridian and
/// bounds that span the whole world, so they are passed on unwrapped.
class LibraryTrailIndex {
  LibraryTrailIndex(List<Trail> ordered)
    : _index = _buildIndex(ordered.where(_isMappable).toList(growable: false));

  final SuperclusterImmutable<Trail> _index;

  /// Beyond this zoom the index holds single trails only.
  static const _leafZoom = 17;

  static SuperclusterImmutable<Trail> _buildIndex(List<Trail> trails) {
    return SuperclusterImmutable<Trail>(
      getX: (t) => t.lon!,
      getY: (t) => t.lat!,
      radius: 40,
      maxZoom: 16,
    )..load(trails);
  }

  /// Unsynced captures have no id, and the map cannot place a trail without a
  /// usable position.
  static bool _isMappable(Trail t) {
    final lat = t.lat;
    final lon = t.lon;
    return t.id.isNotEmpty &&
        lat != null &&
        lon != null &&
        lat.isFinite &&
        lon.isFinite &&
        lat >= -90 &&
        lat <= 90 &&
        lon >= -180 &&
        lon <= 180;
  }

  /// Clusters and single trails inside the box, for the floored [zoom], plus
  /// every trail the box contains.
  LibraryTrailView query({
    required double west,
    required double south,
    required double east,
    required double north,
    required double zoom,
  }) {
    final features = <Map<String, dynamic>>[];
    for (final element in _index.search(
      west,
      south,
      east,
      north,
      zoom.floor(),
    )) {
      element.handle(
        cluster: (c) {
          final cluster = c as ImmutableLayerCluster<Trail>;
          features.add({
            'type': 'Feature',
            'id': cluster.id,
            'properties': {
              'cluster': true,
              'cluster_id': cluster.id,
              'point_count': cluster.childPointCount,
              'point_count_abbreviated': abbreviateClusterCount(
                cluster.childPointCount,
              ),
            },
            'geometry': {
              'type': 'Point',
              'coordinates': [cluster.longitude, cluster.latitude],
            },
          });
        },
        point: (p) {
          final trail = (p as ImmutableLayerPoint<Trail>).originalPoint;
          features.add({
            'type': 'Feature',
            'properties': {
              'id': trail.id,
              'point_count': 1,
              'point_count_abbreviated': '1',
              'is_large': false,
            },
            'geometry': {
              'type': 'Point',
              'coordinates': [trail.lon, trail.lat],
            },
          });
        },
      );
    }

    // The search returns the trails in tree order; the index position
    // restores the order they were loaded in.
    final leaves =
        _index
            .search(west, south, east, north, _leafZoom)
            .whereType<ImmutableLayerPoint<Trail>>()
            .toList()
          ..sort((a, b) => a.index.compareTo(b.index));

    return LibraryTrailView(
      featureCollection: {'type': 'FeatureCollection', 'features': features},
      inView: [for (final leaf in leaves) leaf.originalPoint],
    );
  }
}

/// The label of a cluster: the exact count, or thousands with one decimal.
String abbreviateClusterCount(int count) =>
    count >= 1000 ? '${(count / 1000).toStringAsFixed(1)}k' : count.toString();
