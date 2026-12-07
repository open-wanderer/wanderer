import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/entities/trail_entity.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/store/local_trail_store.dart';

// Pure tests of the tolerant save-response reader and the entity overwrite the
// deferred-upload drain uses. No Store: `flutter test` cannot
// open an ObjectBox Store, so the transaction wiring is pinned separately in
// local_trail_retirement_gate_test.dart.

void main() {
  group('ServerTrailMeasurements.fromRawBody', () {
    test('reads all eight snake_case keys, turning ints into doubles', () {
      final m = ServerTrailMeasurements.fromRawBody({
        'distance': 1234.5,
        'duration': 3600,
        'elevation_gain': 120,
        'elevation_loss': 118.5,
        'min_lat': 47.0,
        'max_lat': 47.1,
        'min_lon': 11.0,
        'max_lon': 11.2,
      });

      expect(m.distance, 1234.5);
      expect(m.duration, 3600.0);
      expect(m.duration, isA<double>());
      expect(m.elevationGain, 120.0);
      expect(m.elevationGain, isA<double>());
      expect(m.elevationLoss, 118.5);
      expect(m.minLat, 47.0);
      expect(m.maxLat, 47.1);
      expect(m.minLon, 11.0);
      expect(m.maxLon, 11.2);
    });

    test('ignores a string value, null, NaN, infinity and a missing key', () {
      final m = ServerTrailMeasurements.fromRawBody({
        'distance': '12',
        'duration': null,
        'elevation_gain': double.nan,
        'elevation_loss': double.infinity,
        'min_lat': double.negativeInfinity,
        // max_lat, min_lon, max_lon missing
      });

      expect(m.distance, isNull);
      expect(m.duration, isNull);
      expect(m.elevationGain, isNull);
      expect(m.elevationLoss, isNull);
      expect(m.minLat, isNull);
      expect(m.maxLat, isNull);
      expect(m.minLon, isNull);
      expect(m.maxLon, isNull);
    });

    test('ignores a bool, a list and a nested map', () {
      final m = ServerTrailMeasurements.fromRawBody({
        'distance': true,
        'duration': [1, 2],
        'elevation_gain': {'v': 1},
      });

      expect(m.distance, isNull);
      expect(m.duration, isNull);
      expect(m.elevationGain, isNull);
    });

    test('an empty map yields all nulls and does not throw', () {
      final m = ServerTrailMeasurements.fromRawBody({});

      expect(m.distance, isNull);
      expect(m.duration, isNull);
      expect(m.elevationGain, isNull);
      expect(m.elevationLoss, isNull);
      expect(m.minLat, isNull);
      expect(m.maxLat, isNull);
      expect(m.minLon, isNull);
      expect(m.maxLon, isNull);
    });

    test('a map with only an id yields all nulls and does not throw', () {
      final m = ServerTrailMeasurements.fromRawBody({'id': 'abc123'});

      expect(m.distance, isNull);
      expect(m.maxLon, isNull);
    });

    test('keeps the valid fields when a sibling field is malformed', () {
      final m = ServerTrailMeasurements.fromRawBody({
        'distance': 500,
        'duration': 'soon',
        'elevation_gain': 10.5,
      });

      expect(m.distance, 500.0);
      expect(m.duration, isNull);
      expect(m.elevationGain, 10.5);
    });
  });

  group('applyServerTrailMeasurements', () {
    TrailEntity cachedRow() {
      final entity = TrailEntity.fromModel(
        Trail.empty().copyWith(
          id: 'local-1-0',
          name: 'Morning loop',
          description: 'recorded offline',
          distance: 900,
          duration: 1000,
          movingDuration: 777,
          elevationGain: 40,
          elevationLoss: 41,
          lat: 47.05,
          lon: 11.05,
          minLat: 46.9,
          maxLat: 47.0,
          minLon: 10.9,
          maxLon: 11.0,
        ),
      );
      entity.photos = ['kept.jpg'];
      return entity;
    }

    test('sets each non-null field on the matching column', () {
      final entity = cachedRow();

      applyServerTrailMeasurements(
        entity,
        const ServerTrailMeasurements(
          distance: 1234.5,
          duration: 3600,
          elevationGain: 120,
          elevationLoss: 118.5,
          minLat: 47.0,
          maxLat: 47.1,
          minLon: 11.0,
          maxLon: 11.2,
        ),
      );

      expect(entity.distance, 1234.5);
      expect(entity.duration, 3600);
      expect(entity.elevationGain, 120);
      expect(entity.elevationLoss, 118.5);
      expect(entity.minLat, 47.0);
      expect(entity.maxLat, 47.1);
      expect(entity.minLon, 11.0);
      expect(entity.maxLon, 11.2);
    });

    test('leaves null fields as they were', () {
      final entity = cachedRow();

      applyServerTrailMeasurements(
        entity,
        const ServerTrailMeasurements(distance: 2000),
      );

      expect(entity.distance, 2000);
      expect(entity.duration, 1000);
      expect(entity.elevationGain, 40);
      expect(entity.elevationLoss, 41);
      expect(entity.minLat, 46.9);
      expect(entity.maxLat, 47.0);
      expect(entity.minLon, 10.9);
      expect(entity.maxLon, 11.0);
    });

    test('never changes movingDuration, lat, lon, name, description or '
        'photos, even when the raw body carries moving_duration, lat and '
        'lon', () {
      final entity = cachedRow();
      final m = ServerTrailMeasurements.fromRawBody({
        'distance': 1234.5,
        'moving_duration': 1,
        'lat': 0.5,
        'lon': 0.6,
        'name': 'Server name',
        'photos': ['server.jpg'],
      });

      applyServerTrailMeasurements(entity, m);

      expect(entity.distance, 1234.5);
      expect(entity.movingDuration, 777);
      expect(entity.lat, 47.05);
      expect(entity.lon, 11.05);
      expect(entity.name, 'Morning loop');
      expect(entity.description, 'recorded offline');
      expect(entity.photos, ['kept.jpg']);
    });

    test('an all-null reading changes nothing', () {
      final entity = cachedRow();

      applyServerTrailMeasurements(
        entity,
        ServerTrailMeasurements.fromRawBody({'id': 'abc'}),
      );

      expect(entity.distance, 900);
      expect(entity.duration, 1000);
      expect(entity.elevationGain, 40);
      expect(entity.elevationLoss, 41);
      expect(entity.maxLon, 11.0);
    });
  });
}
