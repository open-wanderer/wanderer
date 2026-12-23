import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/viewer_block.dart';

Map<String, dynamic> _trailJson() => {
  'id': 'trail-1',
  'name': 'Sample Trail',
  'created': '2026-01-01T00:00:00Z',
  'updated': '2026-01-01T00:00:00Z',
};

void main() {
  group('ViewerBlock.fromJson', () {
    test('reads the block id and its creation time', () {
      final block = ViewerBlock.fromJson(const {
        'id': 'blk000000000001',
        'created': '2026-12-01 00:00:01.000Z',
      });

      expect(block.id, 'blk000000000001');
      expect(block.created, '2026-12-01 00:00:01.000Z');
    });
  });

  group('Trail.viewerBlock', () {
    test('is read from viewer_block', () {
      final trail = Trail.fromJson({
        ..._trailJson(),
        'viewer_block': {
          'id': 'blk000000000001',
          'created': '2026-12-01 00:00:01.000Z',
        },
      });

      expect(trail.viewerBlock?.id, 'blk000000000001');
      expect(trail.viewerBlock?.created, '2026-12-01 00:00:01.000Z');
    });

    test('is null when the answer has no viewer_block', () {
      expect(Trail.fromJson(_trailJson()).viewerBlock, isNull);
    });

    test('is not written back to JSON', () {
      final trail = Trail.fromJson({
        ..._trailJson(),
        'viewer_block': {
          'id': 'blk000000000001',
          'created': '2026-12-01 00:00:01.000Z',
        },
      });

      expect(trail.toJson().containsKey('viewer_block'), isFalse);
      expect(trail.toJson().containsKey('viewerBlock'), isFalse);
    });
  });
}
