import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/util/trail/elevation_save.dart';

void main() {
  DioException refusal(String message, {int status = 503}) {
    final options = RequestOptions(path: '/trail/form');
    return DioException(
      requestOptions: options,
      type: DioExceptionType.badResponse,
      response: Response(
        requestOptions: options,
        statusCode: status,
        data: {'status': status, 'message': message, 'data': {}},
      ),
    );
  }

  group('elevationSaveRefusal', () {
    test('reads the code of a refused elevation step', () {
      expect(
        elevationSaveRefusal(refusal('terrain_unavailable')),
        'terrain_unavailable',
      );
      expect(
        elevationSaveRefusal(refusal('no_terrain_data', status: 422)),
        'no_terrain_data',
      );
    });

    test('is null for every other failure', () {
      expect(elevationSaveRefusal(refusal('Something went wrong')), isNull);
      expect(elevationSaveRefusal(StateError('boom')), isNull);
      expect(
        elevationSaveRefusal(
          DioException(
            requestOptions: RequestOptions(path: '/trail/form'),
            type: DioExceptionType.connectionError,
          ),
        ),
        isNull,
      );
    });
  });

  group('sendWithElevationFallback', () {
    final trail = Trail(
      id: 'trail-1',
      name: 'Morning loop',
      created: DateTime(2026),
      updated: DateTime(2026),
      stagedElevationSource: 'dem',
    );
    Response<dynamic> ok() =>
        Response(requestOptions: RequestOptions(path: '/trail/form'));

    test('sends once when the server accepts the source', () async {
      final sources = <String?>[];
      final sent = await sendWithElevationFallback(
        trail,
        build: (t) async {
          sources.add(t.stagedElevationSource);
          return FormData();
        },
        send: (_) async => ok(),
      );

      expect(sources, ['dem']);
      expect(sent.elevationRefused, isFalse);
    });

    test('sends again without the source when only it was refused', () async {
      final sources = <String?>[];
      final sent = await sendWithElevationFallback(
        trail,
        build: (t) async {
          sources.add(t.stagedElevationSource);
          return FormData();
        },
        send: (_) async {
          if (sources.length == 1) throw refusal('terrain_unavailable');
          return ok();
        },
      );

      expect(sources, ['dem', null]);
      expect(sent.elevationRefused, isTrue);
    });

    test('rethrows any other failure without a second request', () async {
      var sends = 0;
      Future<void> run(Trail t) => sendWithElevationFallback(
        t,
        build: (_) async => FormData(),
        send: (_) async {
          sends++;
          throw refusal('terrain_unavailable');
        },
      );

      // Without a staged source the refusal is not about the source.
      await expectLater(
        run(trail.copyWith(stagedElevationSource: null)),
        throwsA(isA<DioException>()),
      );
      expect(sends, 1);
    });
  });
}
