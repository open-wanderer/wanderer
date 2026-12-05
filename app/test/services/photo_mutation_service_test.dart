import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/services/asset_photo_client.dart';
import 'package:wanderer/services/photo_mutation_service.dart';

void main() {
  late Directory directory;
  late Dio api;
  late PhotoMutationService service;
  late bool maySend;
  late DateTime clock;
  late List<RequestOptions> requests;
  late List<Map<String, String>> uploadReply;
  const target = PhotoTarget.trail('trail0000000001');
  const actor = 'actor0000000001';
  const url = '/api/v1/files/assets/asset0000000001/photo.jpg';
  const assetA = {
    'id': 'asset0000000001',
    'collectionId': 'assets',
    'file': 'photo.jpg',
  };

  setUp(() {
    directory = Directory.systemTemp.createTempSync('photo-mutations');
    api = Dio(BaseOptions(baseUrl: 'https://a.example/api/v1'));
    maySend = false;
    clock = DateTime.utc(2026);
    requests = [];
    uploadReply = [assetA];
    api.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: options.method == 'PUT'
                  ? uploadReply
                  : {'acknowledged': true},
            ),
          );
        },
      ),
    );
    service = PhotoMutationService(
      api: api,
      canSend: (_, _) => maySend,
      documentsDirectory: () async => directory,
      now: () => clock,
    );
  });
  tearDown(() => directory.deleteSync(recursive: true));

  test(
    'pending model resave deduplicates copies and resolves their cover',
    () async {
      final original = File('${directory.path}/picked.jpg')
        ..writeAsBytesSync([1, 2, 3]);
      final first = await service.apply(
        target: target,
        actorId: actor,
        newPhotos: [original.path],
        replacePendingPhotos: true,
      );
      expect(first.pending, isTrue);
      expect(first.pendingPaths, hasLength(1));
      await original.delete();
      final resaved = await service.apply(
        target: target,
        actorId: actor,
        newPhotos: first.pendingPaths,
        replacePendingPhotos: true,
        setCover: true,
        coverPhoto: first.pendingPaths.single,
      );
      expect(resaved.pendingPaths, first.pendingPaths);
      expect(requests, isEmpty);

      maySend = true;
      await service.drain(actor);
      expect(requests.map((request) => request.method), ['PUT', 'PATCH']);
      expect((requests.first.data as FormData).files, hasLength(1));
      expect(requests.last.data, {'asset': 'asset0000000001'});
      final completed = await service.apply(
        target: target,
        actorId: actor,
        existingPhotos: [url],
      );
      expect(completed.photos, [url]);
      expect(completed.pending, isFalse);
    },
  );

  test('removing a pending pick cancels its durable upload', () async {
    final original = File('${directory.path}/picked.jpg')
      ..writeAsBytesSync([1]);
    final first = await service.apply(
      target: target,
      actorId: actor,
      newPhotos: [original.path],
      replacePendingPhotos: true,
    );
    final cancelled = await service.apply(
      target: target,
      actorId: actor,
      newPhotos: const [],
      removedPendingPaths: first.pendingPaths,
    );
    expect(cancelled.pending, isFalse);
    expect(await File(first.pendingPaths.single).exists(), isFalse);
    maySend = true;
    await service.drain(actor);
    expect(requests, isEmpty);
  });

  test(
    'retires both sources but shows one photo for synthetic repeated IDs',
    () async {
      final picks = Directory('${directory.path}/library/${target.id}')
        ..createSync(recursive: true);
      final sources = [
        for (final name in ['first.jpg', 'second.jpg'])
          (File('${picks.path}/$name')..writeAsBytesSync([1, 2, 3])).path,
      ];
      final queued = await service.apply(
        target: target,
        actorId: actor,
        newPhotos: sources,
      );
      final managed = queued.pendingPaths;
      expect(managed.toSet(), hasLength(2));
      expect(managed.every((path) => File(path).existsSync()), isTrue);
      expect(requests, isEmpty);

      // Defensive response shape, not a promise to share a same-target link.
      uploadReply = [assetA, assetA];
      maySend = true;
      final completed = await service.apply(target: target, actorId: actor);
      expect(completed.completedPaths, sources);
      expect(completed.editorUploadReceipts, {
        for (final copy in managed) copy: url,
      });
      expect(managed.any((path) => File(path).existsSync()), isFalse);
      expect(completed.photos, [url]);
      expect(completed.pendingPaths, isEmpty);
      expect(completed.pending, isFalse);
      expect(await service.pendingCount(actor), 0);

      await service.acknowledge(target, actor);
      expect(await service.hasJob(target, actor), isFalse);
      await service.drain(actor);
      expect(requests.single.method, 'PUT');
      expect((requests.single.data as FormData).files, hasLength(2));
    },
  );

  test('cancelling a completed fresh same-trail pick deletes only its synthetic new asset', () async {
    const bytes = [1, 2, 3];
    final root = '${directory.path}/library/${target.id}';
    final original = File('$root/trusted/photo.jpg')
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes);
    final pick = File('$root/new/photo.jpg')
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes);
    maySend = true;
    final trusted = await service.apply(
      target: target,
      actorId: actor,
      newPhotos: [original.path],
    );
    expect(trusted.photos, [url]);
    await service.acknowledge(target, actor);

    maySend = false;
    final queued = await service.apply(
      target: target,
      actorId: actor,
      existingPhotos: trusted.photos,
      newPhotos: [pick.path],
    );
    final managed = queued.pendingPaths.single;
    expect(await File(managed).readAsBytes(), bytes);
    // Go proves fresh-key overlap allocates B; the App consumes that reply.
    const urlB = '/api/v1/files/assets/asset0000000002/copy.jpg';
    uploadReply = [
      {'id': 'asset0000000002', 'collectionId': 'assets', 'file': 'copy.jpg'},
    ];
    maySend = true;
    final completed = await service.apply(target: target, actorId: actor);
    expect(completed.photos, [url, urlB]);
    expect(completed.editorUploadReceipts, {managed: urlB});
    expect(completed.pending, isFalse);
    expect(await service.hasJob(target, actor), isTrue);

    final cancelled = await service.apply(
      target: target,
      actorId: actor,
      existingPhotos: completed.photos,
      removedPendingPaths: [pick.path],
    );
    expect(cancelled.photos, [url]);
    expect(cancelled.pending, isFalse);
    await service.acknowledge(target, actor);
    await service.drain(actor);
    expect(await service.hasJob(target, actor), isFalse);
    expect(requests.map((request) => request.method), ['PUT', 'PUT', 'DELETE']);
    expect(requests.last.uri.path, '/api/v1/assets/asset0000000002');
    expect(requests.last.uri.queryParameters, target.fields);
  });

  test('pending removals survive stale metadata; completed jobs accept server truth', () async {
    final queued = await service.apply(
      target: target,
      actorId: actor,
      removedPhotos: [url],
      existingPhotos: [url],
    );
    expect(queued.photos, isEmpty);
    final resaved = await service.apply(
      target: target,
      actorId: actor,
      existingPhotos: [url],
    );
    expect(resaved.photos, isEmpty);
    expect(requests, isEmpty);
    maySend = true;
    await service.drain(actor);
    expect(requests.single.method, 'DELETE');
    final completed = await service.apply(
      target: target,
      actorId: actor,
      existingPhotos: [url],
    );
    expect(completed.photos, [url]);
    expect(completed.pending, isFalse);
  });
  test(
    'cancelling one pending basename cannot overwrite another copy',
    () async {
      final sources = <String>[];
      for (var i = 1; i <= 3; i++) {
        final folder = Directory('${directory.path}/$i')..createSync();
        final source = File('${folder.path}/photo.jpg')..writeAsBytesSync([i]);
        sources.add(source.path);
      }
      final first = await service.apply(
        target: target,
        actorId: actor,
        newPhotos: sources.take(2).toList(),
        replacePendingPhotos: true,
      );
      final replaced = await service.apply(
        target: target,
        actorId: actor,
        newPhotos: [first.pendingPaths[1], sources[2]],
        removedPendingPaths: [first.pendingPaths[0]],
      );
      expect(replaced.pendingPaths, hasLength(2));
      expect(await File(replaced.pendingPaths[0]).readAsBytes(), [2]);
      expect(await File(replaced.pendingPaths[1]).readAsBytes(), [3]);
    },
  );

  test('Asset cover retries reuse the completed upload receipt', () async {
    final source = File('${directory.path}/picked.jpg')..writeAsBytesSync([1]);
    final thumbnails = <String>[];
    api.interceptors.clear();
    api.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          if (options.data is FormData) {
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
          } else {
            expect(options.method, 'PATCH');
            thumbnails.add((options.data as Map)['asset'] as String);
            if (thumbnails.length == 1) {
              handler.reject(
                DioException(
                  requestOptions: options,
                  response: Response(requestOptions: options, statusCode: 500),
                ),
              );
            } else {
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {'acknowledged': true},
                ),
              );
            }
          }
        },
      ),
    );
    await service.apply(
      target: target,
      actorId: actor,
      newPhotos: [source.path],
      existingPhotos: ['old.jpg'],
      setCover: true,
      coverPhoto: source.path,
    );
    maySend = true;
    await service.drain(actor);
    clock = clock.add(const Duration(seconds: 31));
    await service.drain(actor);
    expect(requests.where((request) => request.data is FormData), hasLength(1));
    expect(thumbnails, ['asset0000000001', 'asset0000000001']);
  });
}
