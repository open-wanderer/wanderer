/// Clustering on the device, in the shape the cluster endpoint of the server
/// answers with.
///
/// Pure Dart on purpose: it knows neither Flutter nor Riverpod, so it is
/// tested without a widget tree.
library;

import 'package:supercluster/supercluster.dart';

/// What the map shows for one visible area.
class ClusterView<T> {
  const ClusterView({required this.featureCollection, required this.inView});

  /// GeoJSON `FeatureCollection` for the cluster source and the markers.
  final Map<String, dynamic> featureCollection;

  /// Every item in the visible area, in the order the index was loaded in.
  final List<T> inView;
}

/// Items with a position, indexed once and queried for every visible area.
///
/// The index options and the feature properties match the server's cluster
/// endpoint, so the cluster layers and the markers cannot tell the two
/// sources apart. The package handles bounds that cross the antimeridian and
/// bounds that span the whole world, so they are passed on unwrapped.
class ClusterIndex<T> {
  /// Items with a blank [idOf] or without a usable position are left out.
  /// Several items may share an id, for example activities on one trail.
  ClusterIndex(
    List<T> ordered, {
    required this.idOf,
    required this.latOf,
    required this.lonOf,
  }) {
    _index = SuperclusterImmutable<T>(
      getX: (item) => lonOf(item)!,
      getY: (item) => latOf(item)!,
      radius: 40,
      maxZoom: 16,
    )..load(ordered.where(_isMappable).toList(growable: false));
  }

  final String Function(T item) idOf;
  final double? Function(T item) latOf;
  final double? Function(T item) lonOf;

  late final SuperclusterImmutable<T> _index;

  /// Beyond this zoom the index holds single items only.
  static const _leafZoom = 17;

  bool _isMappable(T item) {
    final lat = latOf(item);
    final lon = lonOf(item);
    return idOf(item).isNotEmpty &&
        lat != null &&
        lon != null &&
        lat.isFinite &&
        lon.isFinite &&
        lat >= -90 &&
        lat <= 90 &&
        lon >= -180 &&
        lon <= 180;
  }

  /// The items of the cluster with the most of them at [zoom], in the order
  /// the index was loaded in. Of equally large ones, the one that holds the
  /// earliest item. Empty without any items.
  List<T> largestGroup(int zoom) {
    var largest = <ImmutableLayerPoint<T>>[];
    for (final element in _index.search(-180, -90, 180, 90, zoom)) {
      final points = _pointsOf(element).toList()
        ..sort((a, b) => a.index.compareTo(b.index));
      if (points.length > largest.length ||
          (points.length == largest.length &&
              points.first.index < largest.first.index)) {
        largest = points;
      }
    }
    return [for (final point in largest) point.originalPoint];
  }

  /// The whole zoom level at which the cluster splits into several.
  int splitZoomOf(int clusterId) => _index.expansionZoomOf(clusterId);

  /// The items of a cluster, in no particular order.
  List<T> itemsOf(int clusterId) => [
    for (final child in _index.childrenOfById(clusterId))
      for (final point in _pointsOf(child)) point.originalPoint,
  ];

  Iterable<ImmutableLayerPoint<T>> _pointsOf(
    ImmutableLayerElement<T> element,
  ) => switch (element) {
    ImmutableLayerPoint<T>() => [element],
    ImmutableLayerCluster<T>() => _index.childrenOf(element).expand(_pointsOf),
    _ => const [],
  };

  /// Clusters and single items inside the box, for the floored [zoom], plus
  /// every item the box contains.
  ClusterView<T> query({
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
          final cluster = c as ImmutableLayerCluster<T>;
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
          final item = (p as ImmutableLayerPoint<T>).originalPoint;
          features.add({
            'type': 'Feature',
            'properties': {
              'id': idOf(item),
              'point_count': 1,
              'point_count_abbreviated': '1',
              'is_large': false,
            },
            'geometry': {
              'type': 'Point',
              'coordinates': [lonOf(item), latOf(item)],
            },
          });
        },
      );
    }

    // The search returns the items in tree order; the index position
    // restores the order they were loaded in.
    final leaves =
        _index
            .search(west, south, east, north, _leafZoom)
            .whereType<ImmutableLayerPoint<T>>()
            .toList()
          ..sort((a, b) => a.index.compareTo(b.index));

    return ClusterView(
      featureCollection: {'type': 'FeatureCollection', 'features': features},
      inView: [for (final leaf in leaves) leaf.originalPoint],
    );
  }
}

/// The label of a cluster: the exact count, or thousands with one decimal.
String abbreviateClusterCount(int count) =>
    count >= 1000 ? '${(count / 1000).toStringAsFixed(1)}k' : count.toString();
