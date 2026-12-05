import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/services/asset_photo_client.dart';

void main() {
  late Directory directory;
  late Dio api;
  setUp(() {
    directory = Directory.systemTemp.createTempSync('asset-client');
    api = Dio(BaseOptions(baseUrl: 'https://a.example/api/v1'));
  });
  tearDown(() => directory.deleteSync(recursive: true));

  Future<String> photo(String name, int bytes) async {
    final file = File('${directory.path}/$name');
    final handle = await file.open(mode: FileMode.write);
    await handle.truncate(bytes);
    await handle.close();
    return file.path;
  }

  String uploadKey(int index) => index.toRadixString(16).padLeft(32, '0');

  test('batches above the byte budget and waits for each request', () async {
    final paths = [
      for (var i = 0; i < 7; i++) await photo('photo$i.jpg', 40 * 1024 * 1024),
    ];
    final keys = List.generate(paths.length, uploadKey);
    final requests = <RequestOptions>[];
    final releaseFirst = Completer<void>();
    var nextAsset = 0;
    api.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          requests.add(options);
          if (requests.length == 1) await releaseFirst.future;
          final files = (options.data as FormData).files;
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: [
                for (final file in files)
                  {
                    'id': '${nextAsset++}'.padLeft(15, '0'),
                    'collectionId': 'assets',
                    'file': file.value.filename,
                  },
              ],
            ),
          );
        },
      ),
    );
    final operation = AssetPhotoClient(api).upload(
      paths,
      const PhotoTarget.trail('trail0000000001'),
      uploadKeys: keys,
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(requests, hasLength(1));
    releaseFirst.complete();
    final photos = await operation;
    expect(photos, hasLength(7));
    expect(requests.map((r) => (r.data as FormData).files.length), [6, 1]);
    for (final (index, request) in requests.indexed) {
      expect(request.uri.path, '/api/v1/assets');
      expect(request.method, 'PUT');
      final form = request.data as FormData;
      expect(
        form.fields
            .where((entry) => entry.key == 'reuseExactPhoto')
            .map((entry) => entry.value),
        ['true'],
      );
      expect(
        form.fields
            .where((entry) => entry.key != 'reuseExactPhoto')
            .map((entry) => (entry.key, entry.value)),
        [
          ('trail', 'trail0000000001'),
          for (final key in index == 0 ? keys.take(6) : keys.skip(6))
            ('uploadKeys', key),
        ],
      );
      expect(form.files.every((file) => file.key == 'files'), isTrue);
      expect(form.files.map((file) => file.value.filename), [
        for (final i in index == 0 ? [0, 1, 2, 3, 4, 5] : [6]) 'photo$i.jpg',
      ]);
    }
  });

  test('can omit upload keys and preserves each supplied filename', () async {
    final path = await photo('shared.jpg', 1);
    late FormData form;
    api.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          form = options.data as FormData;
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: [
                {'id': 'asset0000000001'},
                {'id': 'asset0000000002'},
              ],
            ),
          );
        },
      ),
    );
    await AssetPhotoClient(api).upload(
      [path, path],
      const PhotoTarget.trail('trail0000000001'),
      filenames: ['first.jpg', 'second.jpg'],
    );
    expect(form.fields.map((entry) => (entry.key, entry.value)), [
      ('trail', 'trail0000000001'),
    ]);
    expect(form.files.map((entry) => entry.value.filename), [
      'first.jpg',
      'second.jpg',
    ]);
  });

  test('rejects invalid or repeated upload keys without sending', () async {
    final path = await photo('shared.jpg', 1);
    var sent = false;
    api.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          sent = true;
          handler.resolve(
            Response(requestOptions: options, statusCode: 200, data: []),
          );
        },
      ),
    );
    final valid = uploadKey(0);
    for (final keys in [
      <String>[],
      [valid],
      [valid, uploadKey(1), uploadKey(2)],
      [valid, valid],
      [valid, '${valid.substring(1)}A'],
      [valid, '${valid.substring(1)}\n'],
      [valid, '$valid\n'],
      [valid, '${valid.substring(1)}"'],
    ]) {
      await expectLater(
        AssetPhotoClient(api).upload(
          [path, path],
          const PhotoTarget.trail('trail0000000001'),
          uploadKeys: keys,
        ),
        throwsArgumentError,
      );
    }
    expect(sent, isFalse);
  });

  test('invalid success does not acknowledge uploads', () async {
    final path = await photo('picked.jpg', 1);
    final client = AssetPhotoClient(api);
    const target = PhotoTarget.trail('trail0000000001');
    final keys = [uploadKey(0), uploadKey(1)];
    final first = {'id': 'asset0000000001'};
    final second = {'id': 'asset0000000002'};
    final progress = <int>[];
    Object? body;
    api.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          final form = options.data as FormData;
          expect(
            form.fields
                .where((entry) => entry.key == 'uploadKeys')
                .map((entry) => entry.value),
            keys,
          );
          handler.resolve(
            Response(requestOptions: options, statusCode: 200, data: body),
          );
        },
      ),
    );
    Future<List<String>> upload() => client.upload(
      [path, path],
      target,
      uploadKeys: keys,
      onProgress: (count, _) async => progress.add(count),
    );

    for (final invalid in [
      [],
      [first],
      [first, second, first],
      [first, null],
      first,
    ]) {
      body = invalid;
      await expectLater(upload(), throwsFormatException);
    }
    expect(progress, isEmpty);
    body = [first, second];
    expect(await upload(), [
      '/api/v1/assets/asset0000000001/file',
      '/api/v1/assets/asset0000000002/file',
    ]);
    expect(progress, [2]);
  });

  const stored = {
    'id': 'asset0000000001',
    'collectionId': 'assets',
    'file': 'stored.jpg',
  };
  const storedUrl = '/api/v1/files/assets/asset0000000001/stored.jpg';

  test('keeps both positions in a synthetic repeated-ID success', () async {
    final path = await photo('picked.jpg', 1);
    final progress = <(int, List<String>)>[];
    api.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) => handler.resolve(
          Response(
            requestOptions: options,
            statusCode: 200,
            data: [stored, stored],
          ),
        ),
      ),
    );
    final uploaded = await AssetPhotoClient(api).upload(
      [path, path],
      const PhotoTarget.trail('trail0000000001'),
      uploadKeys: [uploadKey(0), uploadKey(1)],
      onProgress: (completed, urls) async => progress.add((completed, urls)),
    );
    expect(uploaded, [storedUrl, storedUrl]);
    expect(progress.map((step) => step.$1), [2]);
    expect(progress.single.$2, [storedUrl, storedUrl]);
  });

  test(
    'keeps keyed prefix for a synthetic mixed valid and empty batch',
    () async {
      final paths = [await photo('valid.jpg', 1), await photo('empty.jpg', 0)];
      final keys = [uploadKey(0), uploadKey(1)];
      final requests = <RequestOptions>[];
      final progress = <(int, List<String>)>[];
      api.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests.add(options);
            final form = options.data as FormData;
            final optedIn = form.fields.any(
              (entry) =>
                  entry.key == 'reuseExactPhoto' && entry.value == 'true',
            );
            // Model the BFF preflight: opt-in rejects before processing even
            // the valid part. The ordinary keyed path returns its receipt.
            handler.reject(
              DioException.badResponse(
                statusCode: 400,
                requestOptions: options,
                response: Response(
                  requestOptions: options,
                  statusCode: 400,
                  data: {
                    'message': 'Empty file',
                    if (!optedIn)
                      'detail': {
                        'completedFileCount': 1,
                        'uploadedAssets': [stored],
                        'attachedAssets': [stored],
                      },
                  },
                ),
              ),
            );
          },
        ),
      );
      await expectLater(
        AssetPhotoClient(api).upload(
          paths,
          const PhotoTarget.waypoint('waypoint0000001'),
          uploadKeys: keys,
          onProgress: (completed, urls) async =>
              progress.add((completed, urls)),
        ),
        throwsA(
          isA<DioException>().having(
            (error) => error.response?.statusCode,
            'status',
            400,
          ),
        ),
      );
      expect(progress.map((step) => step.$1), [1]);
      expect(progress.single.$2, [storedUrl]);
      expect(requests, hasLength(1));
      expect(requests.single.method, 'PUT');
      expect(requests.single.uri.path, '/api/v1/assets');
      final form = requests.single.data as FormData;
      expect(form.fields.map((entry) => (entry.key, entry.value)), [
        ('waypoint', 'waypoint0000001'),
        ('uploadKeys', keys[0]),
        ('uploadKeys', keys[1]),
      ]);
      expect(
        form.files.map(
          (part) => (part.key, part.value.filename, part.value.length),
        ),
        [('files', 'valid.jpg', 1), ('files', 'empty.jpg', 0)],
      );
    },
  );

  test('acknowledges a synthetic repeated-ID prefix before the original HTTP error', () async {
    final paths = [
      for (final name in ['first.jpg', 'second.jpg', 'unfinished.jpg'])
        await photo(name, 1),
    ];
    final progress = <(int, List<String>)>[];
    late DioException originalError;
    api.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          originalError = DioException(
            requestOptions: options,
            type: DioExceptionType.badResponse,
            response: Response(
              requestOptions: options,
              statusCode: 504,
              data: {
                'detail': {
                  'completedFileCount': 2,
                  'uploadedAssets': [stored, stored],
                  'attachedAssets': [stored, stored],
                },
              },
            ),
          );
          handler.reject(originalError);
        },
      ),
    );
    await expectLater(
      AssetPhotoClient(api).upload(
        paths,
        const PhotoTarget.waypoint('waypoint0000001'),
        uploadKeys: List.generate(paths.length, uploadKey),
        onProgress: (completed, urls) async => progress.add((completed, urls)),
      ),
      throwsA(
        predicate<DioException>(
          (error) => identical(error, originalError),
          'the original HTTP error',
        ),
      ),
    );
    // The third input has no acknowledgement, even though both of the
    // completed positions point to the same asset.
    expect(progress.map((step) => step.$1), [2]);
    expect(progress.single.$2, [storedUrl, storedUrl]);
  });

  test(
    'retains the HTTP error when the partial receipt is malformed',
    () async {
      final path = await photo('picked.jpg', 1);
      api.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.reject(
              DioException(
                requestOptions: options,
                response: Response(
                  requestOptions: options,
                  statusCode: 409,
                  data: {
                    'code': 'upload_key_conflict',
                    'detail': {
                      'completedFileCount': 1,
                      'uploadedAssets': [null],
                    },
                  },
                ),
              ),
            );
          },
        ),
      );
      await expectLater(
        AssetPhotoClient(api).upload(
          [path, path],
          const PhotoTarget.trail('trail0000000001'),
          uploadKeys: [uploadKey(0), uploadKey(1)],
          onProgress: (_, _) async => fail('Invalid receipt made progress'),
        ),
        throwsA(
          isA<DioException>().having(
            (error) => error.response?.statusCode,
            'status',
            409,
          ),
        ),
      );
    },
  );

  test(
    'rejects an individual file above the route limit without sending',
    () async {
      final path = await photo('large.jpg', AssetPhotoClient.maxFileBytes + 1);
      var sent = false;
      api.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            sent = true;
            handler.resolve(
              Response(requestOptions: options, statusCode: 200, data: []),
            );
          },
        ),
      );
      await expectLater(
        AssetPhotoClient(api)
            .upload([path], const PhotoTarget.summitLog('summitlog000001')),
        throwsArgumentError,
      );
      expect(sent, isFalse);
    },
  );
  test(
    'unresolved legacy removals and covers cannot become asset requests',
    () async {
      var sent = 0;
      api.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            sent++;
            handler.resolve(Response(requestOptions: options, statusCode: 200));
          },
        ),
      );
      final client = AssetPhotoClient(api);
      await expectLater(
        client.remove('old.jpg', const PhotoTarget.trail('trail0000000001')),
        throwsArgumentError,
      );
      await expectLater(
        client.cover('trail0000000001', 'old.jpg'),
        throwsArgumentError,
      );
      expect(sent, 0);
    },
  );
}
