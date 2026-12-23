import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/models/list.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/viewer_block.dart';

import '../provider/moderation/moderation_test_server.dart';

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

  const block = {
    'id': 'blk000000000001',
    'created': '2026-12-01 00:00:01.000Z',
  };

  group('Actor.viewerBlock', () {
    Map<String, dynamic> actorJson() =>
        const TestActor(id: 'actor-bob', preferredUsername: 'bob').toJson();

    test('is read from viewer_block', () {
      final actor = Actor.fromJson({...actorJson(), 'viewer_block': block});

      expect(actor.viewerBlock?.id, 'blk000000000001');
    });

    test('is null when the answer has no viewer_block', () {
      expect(Actor.fromJson(actorJson()).viewerBlock, isNull);
    });

    test('is not written back to JSON', () {
      final actor = Actor.fromJson({...actorJson(), 'viewer_block': block});

      expect(actor.toJson().containsKey('viewer_block'), isFalse);
      expect(actor.toJson().containsKey('viewerBlock'), isFalse);
    });
  });

  group('WandererList.viewerBlock', () {
    const listJson = {'id': 'list-1', 'name': 'A list'};

    test('is read from viewer_block', () {
      final list = WandererList.fromJson({...listJson, 'viewer_block': block});

      expect(list.viewerBlock?.id, 'blk000000000001');
    });

    test('is null when the answer has no viewer_block', () {
      expect(WandererList.fromJson(listJson).viewerBlock, isNull);
    });

    test('is not written back to JSON', () {
      final list = WandererList.fromJson({...listJson, 'viewer_block': block});

      expect(list.toJson().containsKey('viewer_block'), isFalse);
      expect(list.toJson().containsKey('viewerBlock'), isFalse);
    });
  });
}
