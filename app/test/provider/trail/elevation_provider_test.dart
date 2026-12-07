import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/trail/elevation_provider.dart';

class _StubApi extends Api {
  _StubApi(this._dio);

  final Dio _dio;

  @override
  Dio build() => _dio;
}

class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, Object body) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

Dio _dioWith(_RecordingAdapter adapter) =>
    Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
      ..httpClientAdapter = adapter;

ProviderContainer _containerWith(Dio dio) {
  final container = ProviderContainer(
    overrides: [apiProvider.overrideWith(() => _StubApi(dio))],
  );
  addTearDown(container.dispose);
  return container;
}

ElevationState _state({
  bool terrainAvailable = true,
  bool correctable = true,
  bool terrain = false,
  bool fileHeights = true,
}) => ElevationState(
  terrainAvailable: terrainAvailable,
  record: ElevationRecordState(
    correctable: correctable,
    terrain: terrain,
    fileHeights: fileHeights,
  ),
);

void main() {
  group('elevationActionFor', () {
    test('offers the terrain numbers for a record that is not corrected', () {
      expect(
        elevationActionFor(_state(terrain: false)),
        ElevationDirection.dem,
      );
      expect(
        elevationActionFor(_state(terrain: false, fileHeights: false)),
        ElevationDirection.dem,
      );
    });

    test('offers the file heights for a corrected record that has them', () {
      expect(
        elevationActionFor(_state(terrain: true, fileHeights: true)),
        ElevationDirection.file,
      );
    });

    test('offers nothing for a corrected record without file heights', () {
      expect(
        elevationActionFor(_state(terrain: true, fileHeights: false)),
        isNull,
      );
    });

    test('offers nothing for a record that cannot be corrected', () {
      expect(elevationActionFor(_state(correctable: false)), isNull);
    });

    test('offers nothing without terrain data on the server', () {
      expect(elevationActionFor(_state(terrainAvailable: false)), isNull);
    });

    test('offers nothing when the record was not reported', () {
      expect(
        elevationActionFor(const ElevationState(terrainAvailable: true)),
        isNull,
      );
    });

    test('offers nothing for the unavailable state', () {
      expect(elevationActionFor(ElevationState.unavailable), isNull);
    });
  });

  group('parsing', () {
    test('ElevationRecordState reads the three flags', () {
      final record = ElevationRecordState.fromJson({
        'correctable': true,
        'terrain': false,
        'file_heights': true,
      });
      expect(record.correctable, isTrue);
      expect(record.terrain, isFalse);
      expect(record.fileHeights, isTrue);
    });

    test('ElevationRecordState treats missing flags as false', () {
      final record = ElevationRecordState.fromJson({});
      expect(record.correctable, isFalse);
      expect(record.terrain, isFalse);
      expect(record.fileHeights, isFalse);
    });

    test('ElevationCorrection accepts ints and doubles', () {
      final correction = ElevationCorrection.fromJson({
        'id': 'abc123def456ghi',
        'elevation_gain': 120,
        'elevation_loss': 98.5,
        'terrain': true,
        'file_heights': false,
      });
      expect(correction.id, 'abc123def456ghi');
      expect(correction.elevationGain, 120.0);
      expect(correction.elevationLoss, 98.5);
      expect(correction.terrain, isTrue);
      expect(correction.fileHeights, isFalse);
    });
  });

  group('elevationState', () {
    test('parses a 200 answer and sends the id in a list', () async {
      final adapter = _RecordingAdapter(
        (_) => _json(200, {
          'terrain_available': true,
          'records': {
            'abc123def456ghi': {
              'correctable': true,
              'terrain': true,
              'file_heights': true,
            },
          },
        }),
      );
      final container = _containerWith(_dioWith(adapter));

      final state = await container.read(
        elevationStateProvider('trails', 'abc123def456ghi').future,
      );

      expect(state.terrainAvailable, isTrue);
      expect(state.record?.terrain, isTrue);
      expect(elevationActionFor(state), ElevationDirection.file);
      expect(adapter.requests.single.path, '/elevation/state');
      expect(adapter.requests.single.data, {
        'collection': 'trails',
        'ids': ['abc123def456ghi'],
      });
    });

    test('a record missing from the answer has no state', () async {
      final adapter = _RecordingAdapter(
        (_) => _json(200, {'terrain_available': true, 'records': {}}),
      );
      final container = _containerWith(_dioWith(adapter));

      final state = await container.read(
        elevationStateProvider('trails', 'abc123def456ghi').future,
      );

      expect(state.record, isNull);
      expect(elevationActionFor(state), isNull);
    });

    test('a 404 from an older server reads as unavailable', () async {
      final adapter = _RecordingAdapter((_) => _json(404, {'message': 'x'}));
      final container = _containerWith(_dioWith(adapter));

      final state = await container.read(
        elevationStateProvider('trails', 'abc123def456ghi').future,
      );

      expect(state.terrainAvailable, isFalse);
      expect(state.record, isNull);
    });

    test('a thrown error reads as unavailable', () async {
      final adapter = _RecordingAdapter((options) {
        throw DioException.connectionError(
          requestOptions: options,
          reason: 'simulated offline',
        );
      });
      final container = _containerWith(_dioWith(adapter));

      final state = await container.read(
        elevationStateProvider('summit_logs', 'abc123def456ghi').future,
      );

      expect(state.terrainAvailable, isFalse);
      expect(elevationActionFor(state), isNull);
    });
  });

  group('requestElevationCorrection', () {
    test('posts exactly collection, id and direction', () async {
      final adapter = _RecordingAdapter(
        (_) => _json(200, {
          'id': 'abc123def456ghi',
          'elevation_gain': 10,
          'elevation_loss': 20,
          'terrain': false,
          'file_heights': true,
        }),
      );

      final correction = await requestElevationCorrection(
        _dioWith(adapter),
        collection: 'trails',
        id: 'abc123def456ghi',
        direction: ElevationDirection.file,
      );

      expect(adapter.requests.single.path, '/elevation/correct');
      expect(adapter.requests.single.data, {
        'collection': 'trails',
        'id': 'abc123def456ghi',
        'direction': 'file',
      });
      expect(correction.elevationGain, 10.0);
      expect(correction.terrain, isFalse);
    });

    test('lets a refusal propagate', () async {
      final adapter = _RecordingAdapter(
        (_) => _json(422, {'message': 'no_terrain_data'}),
      );

      await expectLater(
        requestElevationCorrection(
          _dioWith(adapter),
          collection: 'trails',
          id: 'abc123def456ghi',
          direction: ElevationDirection.dem,
        ),
        throwsA(isA<DioException>()),
      );
    });
  });

  group('elevationErrorText', () {
    late AppLocalizations l18n;

    setUp(() async {
      l18n = await AppLocalizations.delegate.load(const Locale('en'));
    });

    DioException refused(int status, Object? body) => DioException(
      requestOptions: RequestOptions(path: '/elevation/correct'),
      response: Response(
        requestOptions: RequestOptions(path: '/elevation/correct'),
        statusCode: status,
        data: body,
      ),
      type: DioExceptionType.badResponse,
    );

    test('words a 422 no_terrain_data separately', () {
      expect(
        elevationErrorText(l18n, refused(422, {'message': 'no_terrain_data'})),
        'There is no usable terrain data for this track. Nothing was changed.',
      );
    });

    test('words every other error the same', () {
      const generic =
          'The elevation could not be updated. Nothing was changed.';
      expect(
        elevationErrorText(l18n, refused(502, {'message': 'terrain_failed'})),
        generic,
      );
      expect(elevationErrorText(l18n, refused(500, 'oops')), generic);
      expect(elevationErrorText(l18n, StateError('boom')), generic);
    });
  });
}
