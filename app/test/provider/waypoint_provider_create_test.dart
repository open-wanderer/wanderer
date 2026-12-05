import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/waypoint.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/photo_api_provider.dart';
import 'package:wanderer/provider/waypoint/waypoint_provider.dart';
import 'package:wanderer/services/photo_mutation_service.dart';

/// A backend that always accepts `PUT /waypoint` and answers
/// `POST /waypoint/{id}/file` according to [photoUploadSucceeds].
///
/// The split matters: the photo upload is the largest and most timeout-prone
/// request in the create sequence, so "record created, photos failed" is the
/// common partial failure, not an exotic one.
class _FakeApi extends Api {
  _FakeApi({
    required this.photoUploadSucceeds,
    this.legacyFieldRemoved = false,
  });

  final bool photoUploadSucceeds;
  final bool legacyFieldRemoved;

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

          if (legacyFieldRemoved) {
            if (path == '/waypoint/wpserverid1234/file') {
              handler.reject(
                DioException(
                  requestOptions: options,
                  response: Response(
                    requestOptions: options,
                    statusCode: 400,
                    data: {'message': 'waypoint_photos_form_field_removed'},
                  ),
                ),
              );
              return;
            }
            expect(path, '/assets');
            final form = options.data as FormData;
            expect(Map.fromEntries(form.fields)['waypoint'], 'wpserverid1234');
            expect(form.files.single.value.filename, 'photo.jpg');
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
            return;
          }

          if (!photoUploadSucceeds) {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.connectionTimeout,
              ),
            );
            return;
          }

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
                'photos': ['uploaded.jpg'],
              },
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
    required bool photoUploadSucceeds,
    bool legacyFieldRemoved = false,
  }) {
    final api = _FakeApi(
      photoUploadSucceeds: photoUploadSucceeds,
      legacyFieldRemoved: legacyFieldRemoved,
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
      final pumped = harness(photoUploadSucceeds: true);

      final created = await pumped.container
          .read(waypointSaveProvider.notifier)
          .create(buildWaypoint(), authorId: 'actor1', trailId: 'trail1');

      expect(created.id, 'wpserverid1234');
      expect(pumped.api.requestedPaths, ['/waypoint']);
    });

    test(
      'a successful photo upload returns the record with its photos',
      () async {
        final pumped = harness(photoUploadSucceeds: true);

        final created = await pumped.container
            .read(waypointSaveProvider.notifier)
            .create(
              buildWaypoint(localPhotos: [photoPath]),
              authorId: 'actor1',
              trailId: 'trail1',
              mode: PhotoApiMode.legacy,
            );

        expect(created.photos, ['uploaded.jpg']);
        expect(pumped.api.requestedPaths, [
          '/waypoint',
          '/waypoint/wpserverid1234/file',
        ]);
      },
    );

    test('explicit legacy waypoint create falls back on field removal without creating again', () async {
      final pumped = harness(
        photoUploadSucceeds: true,
        legacyFieldRemoved: true,
      );
      final saved = await pumped.container
          .read(waypointSaveProvider.notifier)
          .create(
            buildWaypoint(localPhotos: [photoPath]),
            authorId: 'actor1',
            trailId: 'trail1',
            mode: PhotoApiMode.legacy,
          );
      expect(saved.id, 'wpserverid1234');
      expect(saved.localPhotos, isEmpty);
      expect(saved.photos, ['/api/v1/files/assets/asset0000000001/photo.jpg']);
      expect(pumped.api.requestedPaths, [
        '/waypoint',
        '/waypoint/wpserverid1234/file',
        '/assets',
      ]);
    });

    test(
      'a failed photo upload throws WaypointPhotoUploadException CARRYING the '
      'created record, so the caller can persist its server id',
      () async {
        final pumped = harness(photoUploadSucceeds: false);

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
                mode: PhotoApiMode.legacy,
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
      final pumped = harness(photoUploadSucceeds: false);

      Object? thrown;
      try {
        await pumped.container
            .read(waypointSaveProvider.notifier)
            .create(
              buildWaypoint(localPhotos: [photoPath]),
              authorId: 'actor1',
              trailId: 'trail1',
              mode: PhotoApiMode.legacy,
            );
      } catch (e) {
        thrown = e;
      }

      expect(thrown, isA<WaypointPhotoUploadException>());
      expect(
        (thrown as WaypointPhotoUploadException).cause,
        isA<DioException>(),
      );
    });
  });
}
