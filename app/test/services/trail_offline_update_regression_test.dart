import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/entities/trail_entity.dart';
import 'package:wanderer/provider/trail/trail_provider.dart';

import 'support/offline_trail_fixture.dart';

// These tests use the old public driver signature too, so the actual failing
// behavior can be reproduced against both published trees before the fix.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'OFF-01 keeps the referenced old bytes when one listed photo fails',
    () async {
      final h = OfflineTrailFixture();
      h.adapter
        ..photo(first, [1, 2, 3])
        ..photo(second, [4, 5, 6]);
      final row = trailRow(photos: [first, second]);
      await h.seed(row);
      final before = h.stored.photos.toList();
      expect(before.map(h.bytes), [
        [1, 2, 3],
        [4, 5, 6],
      ]);

      h.adapter
        ..inventory(row)
        ..photo(first, [12], status: 503)
        ..photo(second, [7, 8, 9]);
      await h.service.downloadTrail(trailModel(row), savedByUserId: account);

      h.reopen();
      final after = h.stored.photos;
      expect(
        (
          references: after.length,
          failedReferenceRetained: after.contains(before.first),
          failedFileExists: h.file(before.first).existsSync(),
        ),
        (references: 2, failedReferenceRetained: true, failedFileExists: true),
      );
      expect(after.first, before.first);
      expect(after.map(h.bytes), [
        [1, 2, 3],
        [7, 8, 9],
      ]);
    },
  );

  test(
    'OFF-02 rejects a cached model even when a different account holds the row',
    () async {
      final h = OfflineTrailFixture();
      h.adapter.photo(first, [1, 2, 3]);
      await h.seed(trailRow(photos: [first]));
      final before = h.stored.photos.single;
      expect(h.bytes(before), [1, 2, 3]);
      final cached = h.stored.toModel();
      expect(cached.isLocal, isTrue);
      expect(cached.photos, isEmpty);

      h.selectAccount(otherAccount);
      h.adapter.offline = true;
      final error = await errorFrom(
        h.service.downloadTrail(cached, savedByUserId: otherAccount),
      );

      expect(
        (
          requests: h.adapter.requests.length,
          references: h.stored.photos.length,
          cachedFileExists: h.file(before).existsSync(),
          rejected: error != null,
        ),
        (requests: 0, references: 1, cachedFileExists: true, rejected: true),
      );
      expect(h.stored.photos, [before]);
      expect(h.bytes(before), [1, 2, 3]);
      expect(h.stored.savedByUserIds, [account]);
    },
  );

  test('OFF-03 a 200 without raw photos is not an empty inventory', () async {
    final h = OfflineTrailFixture();
    h.adapter.photo(first, [1, 2, 3]);
    await h.seed(trailRow(photos: [first]));
    final before = h.stored.photos.single;

    final unknown = trailRow()..remove('photos');
    h.adapter.inventory(unknown, marked: false);
    final decoded = await fetchServerTrail(h.api, trailId);
    expect(decoded.photos, isEmpty);
    expect(h.adapter.requests.single.queryParameters['photoInventory'], isNull);
    h.adapter.requests.clear();
    final error = await errorFrom(
      h.service.downloadTrail(decoded, savedByUserId: account),
    );

    expect(
      (
        references: h.stored.photos.length,
        cachedFileExists: h.file(before).existsSync(),
        rejected: error != null,
      ),
      (references: 1, cachedFileExists: true, rejected: true),
    );
    expect(h.stored.photos.single, before);
    expect(h.bytes(before), [1, 2, 3]);
    expect(h.adapter.requests.single.uri.path, trailPath);
  });

  test(
    'NAV-01 a failed route request preserves the matching saved directions',
    () async {
      final h = OfflineTrailFixture();
      h.adapter.photo(first, [1, 2, 3]);
      final row = trailRow(photos: [first], gpx: true);
      await h.seed(row, gpx: originalGpx);
      final nav = h.stored.navCacheJson;
      expect(nav, contains('Previous directions'));

      h.adapter
        ..inventory(row)
        ..gpx(originalGpx)
        ..json(navPath, {'message': 'Temporary failure'}, status: 503)
        ..photo(first, [5, 6, 7]);
      await h.service.downloadTrail(
        trailModel(row, gpx: originalGpx),
        savedByUserId: account,
      );

      expect(h.stored.navCacheJson, nav);
      expect(h.stored.gpxData, originalGpx);
      expect(h.bytes(h.stored.photos.single), [5, 6, 7]);
    },
  );
}
