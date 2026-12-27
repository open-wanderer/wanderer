import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/trail/elevation_provider.dart';

class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.handler, {this.hold});

  final ResponseBody Function(RequestOptions options) handler;

  /// Holds every answer until it completes.
  final Completer<void>? hold;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    await hold?.future;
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

class _StubApi extends Api {
  _StubApi(this._dio);

  final Dio _dio;

  @override
  Dio build() => _dio;
}

ProviderContainer _containerWith(_RecordingAdapter adapter) {
  final container = ProviderContainer(
    overrides: [apiProvider.overrideWith(() => _StubApi(_dioWith(adapter)))],
  );
  addTearDown(container.dispose);
  return container;
}

ElevationRecordState _record({
  bool correctable = true,
  bool terrain = false,
  bool fileHeights = true,
}) => ElevationRecordState(
  correctable: correctable,
  terrain: terrain,
  fileHeights: fileHeights,
);

ElevationDirection? _action(
  ElevationRecordState record, {
  bool terrainAvailable = true,
}) => elevationActionFor(record, terrainAvailable: terrainAvailable);

Trail _trail({
  String? gpx = 'track.gpx',
  String? domain,
  Actor? author,
  bool elevationDem = false,
  bool fileHasElevation = true,
}) => Trail.empty().copyWith(
  id: 'abc123def456ghi',
  gpx: gpx,
  domain: domain,
  elevationDem: elevationDem,
  fileHasElevation: fileHasElevation,
  expand: author == null ? null : TrailExpand(author: author),
);

Actor _actor({required bool isLocal}) => Actor(
  id: 'actor-id',
  collectionId: 'activitypub_actors',
  collectionName: 'activitypub_actors',
  created: DateTime(2024),
  updated: DateTime(2024),
  username: 'tester',
  preferredUsername: 'tester',
  iri: 'https://example.com/u/tester',
  inbox: 'https://example.com/u/tester/inbox',
  isLocal: isLocal,
  publicKey: '',
  lastFetched: '',
  user: '',
);

void main() {
  group('elevationActionFor', () {
    test('offers the terrain numbers for a record that is not corrected', () {
      expect(_action(_record(terrain: false)), ElevationDirection.dem);
      expect(
        _action(_record(terrain: false, fileHeights: false)),
        ElevationDirection.dem,
      );
    });

    test('offers the file heights for a corrected record that has them', () {
      expect(
        _action(_record(terrain: true, fileHeights: true)),
        ElevationDirection.file,
      );
    });

    test('offers nothing for a corrected record without file heights', () {
      expect(_action(_record(terrain: true, fileHeights: false)), isNull);
    });

    test('offers nothing for a record that cannot be corrected', () {
      expect(_action(_record(correctable: false)), isNull);
    });

    test('offers the file heights without terrain data on the server', () {
      expect(
        _action(
          _record(terrain: true, fileHeights: true),
          terrainAvailable: false,
        ),
        ElevationDirection.file,
      );
    });

    test('offers no terrain numbers without terrain data on the server', () {
      expect(_action(_record(), terrainAvailable: false), isNull);
      expect(
        _action(_record(fileHeights: false), terrainAvailable: false),
        isNull,
      );
      expect(
        _action(
          _record(terrain: true, fileHeights: false),
          terrainAvailable: false,
        ),
        isNull,
      );
    });
  });

  group('ElevationCorrectionsInFlight', () {
    ResponseBody answer(RequestOptions options) => _json(200, {
      'id': (options.data as Map)['id'],
      'elevation_gain': 10,
      'elevation_loss': 20,
    });

    test('a second correction of the same record sends nothing', () async {
      final hold = Completer<void>();
      final adapter = _RecordingAdapter(answer, hold: hold);
      final container = _containerWith(adapter);
      final inFlight = container.read(
        elevationCorrectionsInFlightProvider.notifier,
      );

      final first = inFlight.correct(
        collection: 'trails',
        id: 'x',
        direction: ElevationDirection.dem,
      );
      expect(container.read(elevationCorrectionsInFlightProvider), {
        'trails/x',
      });

      final second = await inFlight.correct(
        collection: 'trails',
        id: 'x',
        direction: ElevationDirection.dem,
      );
      expect(second, isNull);

      final summitLog = inFlight.correct(
        collection: 'summit_logs',
        id: 'x',
        direction: ElevationDirection.file,
      );
      expect(container.read(elevationCorrectionsInFlightProvider), {
        'trails/x',
        'summit_logs/x',
      });

      await pumpEventQueue();
      final collections = adapter.requests
          .map((r) => (r.data as Map)['collection'])
          .toList();
      expect(collections.where((c) => c == 'trails'), hasLength(1));
      expect(collections.where((c) => c == 'summit_logs'), hasLength(1));

      hold.complete();
      expect((await first)?.id, 'x');
      expect((await summitLog)?.id, 'x');
      expect(container.read(elevationCorrectionsInFlightProvider), isEmpty);
      expect(adapter.requests, hasLength(2));
    });

    test('clears the record after a failure', () async {
      final adapter = _RecordingAdapter(
        (_) => _json(409, {'message': 'correction_in_progress'}),
      );
      final container = _containerWith(adapter);

      await expectLater(
        container
            .read(elevationCorrectionsInFlightProvider.notifier)
            .correct(
              collection: 'trails',
              id: 'x',
              direction: ElevationDirection.dem,
            ),
        throwsA(isA<DioException>()),
      );
      expect(container.read(elevationCorrectionsInFlightProvider), isEmpty);
    });
  });

  group('trailElevationState', () {
    test('reads the flags of an editable local trail', () {
      final state = trailElevationState(
        _trail(elevationDem: true, fileHasElevation: false),
        editable: true,
      );
      expect(state.correctable, isTrue);
      expect(state.terrain, isTrue);
      expect(state.fileHeights, isFalse);
    });

    test('is not correctable without edit rights or a gpx', () {
      expect(
        trailElevationState(_trail(), editable: false).correctable,
        isFalse,
      );
      expect(
        trailElevationState(_trail(gpx: null), editable: true).correctable,
        isFalse,
      );
      expect(
        trailElevationState(_trail(gpx: ''), editable: true).correctable,
        isFalse,
      );
    });

    test('is not correctable for a remote author', () {
      expect(
        trailElevationState(
          _trail(domain: 'remote.example'),
          editable: true,
        ).correctable,
        isFalse,
      );
      expect(
        trailElevationState(
          _trail(author: _actor(isLocal: false)),
          editable: true,
        ).correctable,
        isFalse,
      );
    });

    test('an expanded local author wins over the domain', () {
      expect(
        trailHasLocalAuthor(
          _trail(domain: 'remote.example', author: _actor(isLocal: true)),
        ),
        isTrue,
      );
    });
  });

  group('parsing', () {
    test('Trail reads the elevation flags and defaults them to false', () {
      final json = _trail().toJson()
        ..remove('elevation_dem')
        ..remove('file_has_elevation');
      final plain = Trail.fromJson(json);
      expect(plain.elevationDem, isFalse);
      expect(plain.fileHasElevation, isFalse);

      final corrected = Trail.fromJson({
        ...json,
        'elevation_dem': true,
        'file_has_elevation': true,
      });
      expect(corrected.elevationDem, isTrue);
      expect(corrected.fileHasElevation, isTrue);
    });

    test('a trail from the record API knows its local author', () {
      // The server's actor JSON carries is_local, not isLocal.
      final author = _actor(isLocal: false).toJson()
        ..remove('is_local')
        ..remove('isLocal');
      Trail parse(bool isLocal) => Trail.fromJson({
        ..._trail(domain: 'remote.example').toJson(),
        'expand': {
          'author': {...author, 'is_local': isLocal},
        },
      });

      expect(trailHasLocalAuthor(parse(true)), isTrue);
      expect(
        trailElevationState(parse(true), editable: true).correctable,
        isTrue,
      );
      expect(trailHasLocalAuthor(parse(false)), isFalse);
    });

    test('ElevationCorrection accepts ints and doubles', () {
      final correction = ElevationCorrection.fromJson({
        'id': 'abc123def456ghi',
        'elevation_gain': 120,
        'elevation_loss': 98.5,
      });
      expect(correction.id, 'abc123def456ghi');
      expect(correction.elevationGain, 120.0);
      expect(correction.elevationLoss, 98.5);
    });
  });

  group('requestElevationCorrection', () {
    test('posts exactly collection, id and direction', () async {
      final adapter = _RecordingAdapter(
        (_) => _json(200, {
          'id': 'abc123def456ghi',
          'elevation_gain': 10,
          'elevation_loss': 20,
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
