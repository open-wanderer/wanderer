import 'dart:async';
import 'dart:convert';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/entities/trail_entity.dart';
import 'package:wanderer/util/image_cache.dart';

import 'support/offline_trail_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final assets in [true, false]) {
    test(
      '${assets ? 'asset' : 'legacy'} first download persists files without inventory requests',
      () async {
        final h = OfflineTrailFixture();
        final photos = assets
            ? [
                first,
                second,
                '/api/v1/files/assets/asset0000000003/preview.svg',
              ]
            : ['one.jpg', 'two.jpg', 'preview.svg'];
        final expected = <List<int>>[
          [1, 2, 3],
          [4, 5, 6],
          utf8.encode('<svg xmlns="http://www.w3.org/2000/svg"/>'),
        ];
        final urls = assets
            ? photos
            : photos.map((p) => '/api/v1/files/trails/$trailId/$p').toList();
        for (var index = 0; index < photos.length; index++) {
          h.adapter.photo(urls[index], expected[index]);
        }

        final result = await h.service.downloadTrail(
          trailModel(trailRow(photos: photos, thumbnail: 1)),
          savedByUserId: account,
        );
        final saved = h.stored;
        expect(result.isPartial, isFalse);
        expect(saved.photos.toSet(), hasLength(3));
        expect(saved.photos.last, endsWith('.svg'));
        expect(saved.photos.map(h.bytes), [
          expected[1],
          expected[0],
          expected[2],
        ]);
        expect(
          saved.toModel().localPhotos.first,
          h.file(saved.photos.first).path,
        );
        expect(
          h.adapter.requests.map((request) => request.uri.path),
          unorderedEquals(urls),
        );
        expect(
          h.adapter.requests.every(
            (request) => request.uri.host == 'fixture.example',
          ),
          isTrue,
        );
      },
    );
  }

  test(
    'successful refresh uses a new path and evicts the retired decoded image',
    () async {
      final h = OfflineTrailFixture();
      h.adapter.photo(first, [1]);
      final row = trailRow(photos: [first]);
      await h.seed(row);
      final file = h.file(h.stored.photos.single);
      final key = FileImage(file);
      final cache = PaintingBinding.instance.imageCache;
      cache.putIfAbsent(
        key,
        () => OneFrameImageStreamCompleter(Completer<ImageInfo>().future),
      );
      expect(cache.containsKey(key), isTrue);
      h.adapter
        ..inventory(row)
        ..photo(first, [2]);

      final result = await h.service.refreshTrail(
        trailId,
        savedByUserId: account,
      );
      expect(result.isPartial, isFalse);
      expect(cache.containsKey(key), isFalse);
      expect(file.existsSync(), isFalse);
      expect(h.bytes(h.stored.photos.single), [2]);
    },
  );

  for (final status in [300, 302, 304, 307]) {
    test('a final $status response is not saved as a photo', () async {
      final h = OfflineTrailFixture();
      const path = '/api/v1/bad.jpg';
      h.adapter.photo(path, utf8.encode('<html>moved</html>'), status: status);
      final result = await h.service.downloadTrail(
        trailModel(trailRow(photos: [path])),
        savedByUserId: account,
      );
      expect(result.photosUnavailable, 1);
      expect(h.stored.photos, isEmpty);
      expect(h.files, isEmpty);
    });
  }

  test(
    'offline photo cookies stay on the configured origin across redirects',
    () async {
      final h = OfflineTrailFixture();
      const direct = '/api/v1/direct.jpg';
      const redirect = '/api/v1/redirect.jpg';
      h.adapter
        ..photo(direct, [1])
        ..photo('/photo.jpg', [2])
        ..photo('/foreign.jpg', [3])
        ..handlers[redirect] = (_) => ResponseBody.fromBytes(
          [],
          302,
          headers: {
            'location': ['https://sub.fixture.example/photo.jpg'],
          },
        );
      final jar = CookieJar();
      await jar.saveFromResponse(Uri.parse(server), [
        Cookie('pb_auth', 'session')
          ..domain = 'fixture.example'
          ..path = '/'
          ..secure = true,
      ]);
      expect(
        await jar.loadForRequest(
          Uri.parse('https://sub.fixture.example/photo.jpg'),
        ),
        isNotEmpty,
      );
      final previousJar = WandererImageCacheManager.cookieJar;
      final previousHost = WandererImageCacheManager.serverHost;
      WandererImageCacheManager.cookieJar = jar;
      WandererImageCacheManager.serverHost = 'fixture.example';
      addTearDown(() {
        WandererImageCacheManager.cookieJar = previousJar;
        WandererImageCacheManager.serverHost = previousHost;
      });

      await h.service.downloadTrail(
        trailModel(
          trailRow(
            photos: [
              direct,
              redirect,
              'https://sub.fixture.example/foreign.jpg',
            ],
          ),
        ),
        savedByUserId: account,
      );
      final local = h.adapter.requests.where(
        (request) => request.uri.host == 'fixture.example',
      );
      expect(local, hasLength(2));
      expect(
        local.every(
          (request) => request.headers['cookie'] == 'pb_auth=session',
        ),
        isTrue,
      );
      final other = h.adapter.requests.where(
        (request) => request.uri.host == 'sub.fixture.example',
      );
      expect(other, hasLength(2));
      expect(
        other.every((request) => !request.headers.containsKey('cookie')),
        isTrue,
      );
      expect(h.stored.photos.map(h.bytes), [
        [1],
        [2],
        [3],
      ]);
    },
  );
}
