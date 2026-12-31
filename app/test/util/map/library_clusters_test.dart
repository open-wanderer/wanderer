import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/util/map/library_clusters.dart';

Trail _trail(String id, double? lat, double? lon) => Trail(
  id: id,
  name: 'Trail $id',
  lat: lat,
  lon: lon,
  created: DateTime(2024),
  updated: DateTime(2024),
);

ClusterIndex<Trail> _index(List<Trail> trails) => ClusterIndex(
  trails,
  idOf: (t) => t.id,
  latOf: (t) => t.lat,
  lonOf: (t) => t.lon,
);

ClusterView<Trail> _world(ClusterIndex<Trail> index, {double zoom = 0}) =>
    index.query(west: -180, south: -80, east: 180, north: 80, zoom: zoom);

List<Map<String, dynamic>> _features(ClusterView<Trail> view) =>
    (view.featureCollection['features'] as List).cast<Map<String, dynamic>>();

/// Trails on both sides of longitude 180 plus a scatter over the rest.
List<Trail> _generated() {
  final random = Random(7);
  double wrap(double lon) =>
      lon > 180 ? lon - 360 : (lon < -180 ? lon + 360 : lon);
  final trails = <Trail>[];
  for (var i = 0; i < 150; i++) {
    trails.add(
      _trail(
        'east$i',
        random.nextDouble() * 20 - 5,
        wrap(179.5 + (random.nextDouble() - 0.5) * 3),
      ),
    );
    trails.add(
      _trail(
        'west$i',
        random.nextDouble() * 20 - 5,
        wrap(-179.5 + (random.nextDouble() - 0.5) * 3),
      ),
    );
  }
  for (var i = 0; i < 200; i++) {
    trails.add(
      _trail(
        'any$i',
        random.nextDouble() * 120 - 50,
        random.nextDouble() * 359 - 179.5,
      ),
    );
  }
  return trails;
}

bool _lonInside(double lon, double west, double east) {
  if (east - west >= 360) return true;
  for (var k = -3; k <= 3; k++) {
    final shifted = lon + 360 * k;
    if (shifted >= west && shifted <= east) return true;
  }
  return false;
}

void main() {
  group('feature shape', () {
    test('a cluster carries the properties of the server', () {
      final index = _index([
        _trail('a', 47.0, 11.0),
        _trail('b', 47.00001, 11.00001),
      ]);

      final features = _features(_world(index, zoom: 10));

      expect(features, hasLength(1));
      final cluster = features.single;
      expect(cluster['type'], 'Feature');
      expect(cluster['id'], isA<int>());
      final properties = cluster['properties'] as Map<String, dynamic>;
      expect(properties['cluster'], isTrue);
      expect(properties['cluster_id'], cluster['id']);
      expect(properties['point_count'], 2);
      expect(properties['point_count_abbreviated'], '2');
      final geometry = cluster['geometry'] as Map<String, dynamic>;
      expect(geometry['type'], 'Point');
      final coordinates = geometry['coordinates'] as List;
      expect(coordinates[0], closeTo(11.0, 0.001));
      expect(coordinates[1], closeTo(47.0, 0.001));
    });

    test('a single trail carries its id and a count of one', () {
      final index = _index([_trail('solo', 47.5, 11.5)]);

      final features = _features(_world(index, zoom: 3));

      expect(features, hasLength(1));
      final properties = features.single['properties'] as Map<String, dynamic>;
      expect(properties, {
        'id': 'solo',
        'point_count': 1,
        'point_count_abbreviated': '1',
        'is_large': false,
      });
      expect(features.single['geometry'], {
        'type': 'Point',
        'coordinates': [11.5, 47.5],
      });
    });

    test('an isolated trail is a single feature at every zoom', () {
      final index = _index([
        _trail('a', 47.0, 11.0),
        _trail('far', -33.0, 151.0),
      ]);

      for (var zoom = 0.0; zoom <= 18; zoom++) {
        final single = _features(_world(index, zoom: zoom))
            .where((f) => (f['properties'] as Map)['id'] == 'far');
        expect(single, hasLength(1), reason: 'zoom $zoom');
      }
    });
  });

  group('clustering options', () {
    test('two trails closer than the radius are one cluster at zoom 16', () {
      final index = _index([
        _trail('a', 47.0, 11.0),
        _trail('b', 47.000009, 11.0),
      ]);

      final features = _features(_world(index, zoom: 16));

      expect(features, hasLength(1));
      expect((features.single['properties'] as Map)['point_count'], 2);
    });

    test('at zoom 17 and above every trail is a single feature', () {
      final index = _index([
        _trail('a', 47.0, 11.0),
        _trail('b', 47.000009, 11.0),
      ]);

      for (final zoom in [17.0, 18.0, 22.0]) {
        final features = _features(_world(index, zoom: zoom));
        expect(features, hasLength(2), reason: 'zoom $zoom');
        expect(
          features.every((f) => (f['properties'] as Map)['point_count'] == 1),
          isTrue,
        );
      }
    });

    test(
      'trails with identical coordinates form one cluster below zoom 17',
      () {
        final index = _index([
          _trail('a', 47.0, 11.0),
          _trail('b', 47.0, 11.0),
        ]);

        final features = _features(_world(index, zoom: 12));
        final view = _world(index, zoom: 12);

        expect(features, hasLength(1));
        expect((features.single['properties'] as Map)['point_count'], 2);
        expect(view.inView.map((t) => t.id), ['a', 'b']);
      },
    );

    test('the zoom is floored, never rounded', () {
      final trails = _generated();
      final index = _index(trails);

      final fractional = _world(index, zoom: 11.99);
      final floored = _world(index, zoom: 11);
      final rounded = _world(index, zoom: 12);

      List<int> counts(ClusterView<Trail> v) =>
          _features(v)
              .map((f) => (f['properties'] as Map)['point_count'] as int)
              .toList()
            ..sort();
      expect(counts(fractional), counts(floored));
      expect(counts(fractional), isNot(counts(rounded)));
    });
  });

  group('labels', () {
    test('counts below a thousand are exact, above one decimal of k', () {
      expect(abbreviateClusterCount(1), '1');
      expect(abbreviateClusterCount(999), '999');
      expect(abbreviateClusterCount(1000), '1.0k');
      expect(abbreviateClusterCount(1050), '1.1k');
      expect(abbreviateClusterCount(59999), '60.0k');
    });
  });

  group('visible area', () {
    final trails = _generated();
    final index = _index(trails);

    final areas = <(double, double)>[
      (170, 180),
      (170, 190),
      (-190, -170),
      (-250, 110),
      (-400, 400),
      (7, 12),
    ];

    for (final (west, east) in areas) {
      test('bounds $west to $east return what a wrap check finds', () {
        final expected = trails
            .where(
              (t) =>
                  _lonInside(t.lon!, west, east) &&
                  t.lat! >= -80 &&
                  t.lat! <= 80,
            )
            .map((t) => t.id)
            .toSet();

        final view = index.query(
          west: west,
          south: -80,
          east: east,
          north: 80,
          zoom: 5,
        );

        expect(view.inView.map((t) => t.id).toSet(), expected);
        expect(view.inView, hasLength(expected.length));
        expect(expected, isNotEmpty);
      });
    }

    test('the trails in view keep the order they were loaded in', () {
      final view = _world(index);

      final positions = view.inView.map((t) => trails.indexOf(t)).toList();

      expect(positions, [...positions]..sort());
      expect(view.inView, hasLength(trails.length));
    });

    test('a trail exactly on the east bound is in view', () {
      final edge = _index([
        _trail('on-edge', 47.0, 12.0),
        _trail('outside', 47.0, 12.5),
      ]);

      final view = edge.query(
        west: 10,
        south: 46,
        east: 12,
        north: 48,
        zoom: 9,
      );

      expect(view.inView.map((t) => t.id), ['on-edge']);
    });
  });

  group('unusable trails', () {
    test('a blank id, a missing or invalid position never reach the index', () {
      final index = _index([
        _trail('', 47.0, 11.0),
        _trail('no-lat', null, 11.0),
        _trail('no-lon', 47.0, null),
        _trail('nan', 47.0, double.nan),
        _trail('inf', double.infinity, 11.0),
        _trail('lat91', 91, 11.0),
        _trail('lat-91', -91, 11.0),
        _trail('lon181', 47.0, 181),
        _trail('lon-181', 47.0, -181),
        _trail('fine', 47.0, 11.0),
      ]);

      final view = _world(index, zoom: 17);

      expect(view.inView.map((t) => t.id), ['fine']);
      expect(_features(view), hasLength(1));
    });

    test('an empty library is empty', () {
      final view = _world(_index(const []));

      expect(view.inView, isEmpty);
      expect(view.featureCollection, {
        'type': 'FeatureCollection',
        'features': <Object>[],
      });
    });

    test('a single trail gives one feature and one entry', () {
      final view = _world(_index([_trail('only', 10.0, 20.0)]));

      expect(_features(view), hasLength(1));
      expect(view.inView.map((t) => t.id), ['only']);
    });
  });

  group('largest group', () {
    test('holds every item of the biggest cluster, in load order', () {
      final index = _index([
        _trail('far', -33.0, 151.0),
        _trail('b', 47.0, 11.0),
        _trail('a', 47.0001, 11.0001),
        _trail('b', 47.0, 11.0),
      ]);

      expect(index.largestGroup(10).map((t) => t.id), ['b', 'a', 'b']);
    });

    test('of equally large ones it is the one with the earliest item', () {
      final index = _index([
        _trail('first', -33.0, 151.0),
        _trail('second', 47.0, 11.0),
      ]);

      expect(index.largestGroup(10).single.id, 'first');
    });

    test('is empty without items', () {
      expect(_index(const []).largestGroup(10), isEmpty);
    });
  });

  test('a cluster splits at the zoom it says, and not before', () {
    final index = _index([
      _trail('a', 47.0, 11.0),
      _trail('b', 47.02, 11.03),
      _trail('far', -33.0, 151.0),
    ]);
    List<Map<String, dynamic>> at(int zoom) =>
        (index
                    .query(
                      west: -180,
                      south: -90,
                      east: 180,
                      north: 90,
                      zoom: zoom.toDouble(),
                    )
                    .featureCollection['features']!
                as List)
            .cast();

    final cluster = at(2)
        .firstWhere((f) => (f['properties'] as Map)['point_count'] == 2);
    final id = (cluster['properties'] as Map)['cluster_id'] as int;
    final zoom = index.splitZoomOf(id);

    expect(zoom, greaterThan(3), reason: 'several levels further in');
    expect(at(zoom - 1), hasLength(2));
    expect(at(zoom), hasLength(3));
    expect(index.itemsOf(id).map((t) => t.id), unorderedEquals(['a', 'b']));
  });
}
