import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/waypoint.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/waypoint/waypoint_provider.dart';
import 'package:wanderer/services/photo_mutation_service.dart';

/// A backend that commits `PUT /waypoint` before the separate Asset request.
///
/// The split matters: the photo upload is the largest and most timeout-prone
/// request in the create sequence, so "record created, photos failed" is the
/// common partial failure, not an exotic one.
class _FakeApi extends Api {
  _FakeApi({this.afterCreate, this.uploadUnavailable = false});

  final void Function()? afterCreate;
  final bool uploadUnavailable;

  final List<String> requestedPaths = [];

  @override
  Dio build() {
    final dio = Dio(BaseOptions(baseUrl: 'https://test.local/api/v1'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          final path = options.uri.path.replaceFirst('/api/v1', '');
          requestedPaths.add(path);

          if (path == '/waypoint') {
            expect((options.data as Map).containsKey('photos'), isFalse);
            afterCreate?.call();
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'id': 'wpserverid1234',
                  'lat': 47.0,
                  'lon': 11.0,
                  'author': '000000000000000',
                  'created': '2026-01-01T00:00:00Z',
                  'updated': '2026-01-01T00:00:00Z',
                  'photos': <String>[],
                },
              ),
            );
            return;
          }

          expect(path, '/assets');
          expect(options.method, 'PUT');
          final form = options.data as FormData;
          expect(Map.fromEntries(form.fields)['waypoint'], 'wpserverid1234');
          expect(form.files.single.value.filename, 'photo.jpg');
          if (uploadUnavailable) {
            handler.reject(
              DioException(
                requestOptions: options,
                response: Response(requestOptions: options, statusCode: 503),
              ),
            );
            return;
          }

          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: [
                {
                  'id': 'asset0000000001',
                  'collectionId': 'assets',
                  'file': 'photo.jpg',
                },
              ],
            ),
          );
        },
      ),
    );
    return dio;
  }
}

void main() {
  late Directory tempDir;
  late String photoPath;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('wp_create_test');
    photoPath = '${tempDir.path}/photo.jpg';
    File(photoPath).writeAsBytesSync([1, 2, 3]);
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  ({ProviderContainer container, _FakeApi api}) harness({
    bool losePickAfterCreate = false,
    bool uploadUnavailable = false,
  }) {
    final api = _FakeApi(
      afterCreate: losePickAfterCreate ? File(photoPath).deleteSync : null,
      uploadUnavailable: uploadUnavailable,
    );
    final container = ProviderContainer(
      overrides: [
        apiProvider.overrideWith(() => api),
        photoMutationServiceProvider.overrideWith(
          (ref) => PhotoMutationService(
            api: ref.read(apiProvider),
            documentsDirectory: () async => tempDir,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    return (container: container, api: api);
  }

  Waypoint buildWaypoint({List<String> localPhotos = const []}) {
    return Waypoint(
      id: '',
      lat: 47.0,
      lon: 11.0,
      author: '000000000000000',
      created: DateTime(2026),
      updated: DateTime(2026),
      localKey: 'local-1-1',
      localPhotos: localPhotos,
    );
  }

  group('WaypointSave.create photo-upload partial failure', () {
    test('a waypoint with no photos creates and returns the record', () async {
      final pumped = harness();

      final created = await pumped.container
          .read(waypointSaveProvider.notifier)
          .create(buildWaypoint(), authorId: 'actor1', trailId: 'trail1');

      expect(created.id, 'wpserverid1234');
      expect(pumped.api.requestedPaths, ['/waypoint']);
    });

    test(
      'a successful photo upload returns the record with its photos',
      () async {
        final pumped = harness();

        final created = await pumped.container
            .read(waypointSaveProvider.notifier)
            .create(
              buildWaypoint(localPhotos: [photoPath]),
              authorId: 'actor1',
              trailId: 'trail1',
            );

        expect(created.photos, [
          '/api/v1/files/assets/asset0000000001/photo.jpg',
        ]);
        expect(pumped.api.requestedPaths, ['/waypoint', '/assets']);
      },
    );

    test(
      'a real Asset failure leaves the pick queued under the created ID',
      () async {
        final pumped = harness(uploadUnavailable: true);
        final saved = await pumped.container
            .read(waypointSaveProvider.notifier)
            .create(
              buildWaypoint(localPhotos: [photoPath]),
              authorId: 'actor1',
              trailId: 'trail1',
            );
        expect(saved.id, 'wpserverid1234');
        expect(File(saved.localPhotos.single).readAsBytesSync(), [1, 2, 3]);
        expect(saved.photos, isEmpty);
        expect(pumped.api.requestedPaths, ['/waypoint', '/assets']);
      },
    );

    test(
      'a failed photo upload throws WaypointPhotoUploadException CARRYING the '
      'created record, so the caller can persist its server id',
      () async {
        final pumped = harness(losePickAfterCreate: true);

        // Before this, the failure surfaced as a bare DioException and the
        // created record's id was lost. The drain then re-entered step 3 with
        // the waypoint still holding a `local-…` sentinel id and ran
        // `PUT /waypoint` again -- a duplicate waypoint on the server, with no
        // idempotency key to reconcile it.
        await expectLater(
          pumped.container
              .read(waypointSaveProvider.notifier)
              .create(
                buildWaypoint(localPhotos: [photoPath]),
                authorId: 'actor1',
                trailId: 'trail1',
              ),
          throwsA(
            isA<WaypointPhotoUploadException>().having(
              (e) => e.created.id,
              'created.id',
              'wpserverid1234',
            ),
          ),
        );

        // The record really was created -- exactly once.
        expect(
          pumped.api.requestedPaths.where((p) => p == '/waypoint').length,
          1,
        );
      },
    );

    test('the underlying transport failure is retained as `cause`, so a photo '
        'failure stays diagnosable rather than being flattened', () async {
      final pumped = harness(losePickAfterCreate: true);

      Object? thrown;
      try {
        await pumped.container
            .read(waypointSaveProvider.notifier)
            .create(
              buildWaypoint(localPhotos: [photoPath]),
              authorId: 'actor1',
              trailId: 'trail1',
            );
      } catch (e) {
        thrown = e;
      }

      expect(thrown, isA<WaypointPhotoUploadException>());
      expect(
        (thrown as WaypointPhotoUploadException).cause,
        isA<FileSystemException>(),
      );
    });
  });
}
