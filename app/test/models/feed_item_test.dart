import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/feed_item.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/list.dart';

// Minimal valid JSON for Trail
// Required fields from the Trail factory (non-default, non-nullable)
Map<String, dynamic> _minimalTrailJson() => {
      'id': 'trail-1',
      'name': 'Test Trail',
      'created': '2024-01-01T00:00:00.000Z',
      'updated': '2024-01-01T00:00:00.000Z',
    };

// Minimal valid JSON for WandererList
// Required fields from the WandererList factory (non-default, non-nullable)
Map<String, dynamic> _minimalListJson() => {
      'id': 'list-1',
      'name': 'Test List',
    };

Map<String, dynamic> _summitLogJson() => {
  'id': 'summit_loglog-1',
  'actor': 'actor-1',
  'type': 'summit_log',
  'created': '2024-01-01 00:00:00.000Z',
  'expand': {
    'item': {
      'id': 'log-1',
      'date': '2024-01-01 00:00:00.000Z',
      'collectionId': 'summit_logs',
      'collectionName': 'summit_logs',
      'created': '2024-01-01T00:00:00.000Z',
      'updated': '2024-01-01T00:00:00.000Z',
      'expand': {'trail': _minimalTrailJson()},
    },
  },
};

void main() {
  group('FeedItem.fromJson', () {
    test('type "trail" returns FeedItemTrail with Trail', () {
      final json = {
        'id': 'feed-1',
        'actor': 'actor-1',
        'type': 'trail',
        'created': '2024-01-01 00:00:00.000Z',
        'expand': {
          'item': _minimalTrailJson(),
        },
      };

      final result = FeedItem.fromJson(json);

      expect(result, isA<FeedItemTrail>());
      final trailItem = result as FeedItemTrail;
      expect(trailItem.id, 'feed-1');
      expect(trailItem.actor, 'actor-1');
      expect(trailItem.type, 'trail');
      expect(trailItem.created, '2024-01-01 00:00:00.000Z');
      expect(trailItem.trail, isA<Trail>());
      expect(trailItem.trail.id, 'trail-1');
    });

    test('type "list" returns FeedItemList with WandererList', () {
      final json = {
        'id': 'feed-2',
        'actor': 'actor-1',
        'type': 'list',
        'created': '2024-01-01 00:00:00.000Z',
        'expand': {
          'item': _minimalListJson(),
        },
      };

      final result = FeedItem.fromJson(json);

      expect(result, isA<FeedItemList>());
      final listItem = result as FeedItemList;
      expect(listItem.id, 'feed-2');
      expect(listItem.actor, 'actor-1');
      expect(listItem.type, 'list');
      expect(listItem.created, '2024-01-01 00:00:00.000Z');
      expect(listItem.list, isA<WandererList>());
      expect(listItem.list.id, 'list-1');
    });

    test('absent expand.item throws FormatException', () {
      final json = {
        'id': 'feed-3',
        'actor': 'actor-1',
        'type': 'trail',
        'created': '2024-01-01 00:00:00.000Z',
        'expand': <String, dynamic>{}, // item key is missing
      };

      expect(() => FeedItem.fromJson(json), throwsA(isA<FormatException>()));
    });

    test('unknown type with expand.item present throws UnsupportedError', () {
      final json = {
        'id': 'feed-4',
        'actor': 'actor-1',
        'type': 'unknown_type',
        'created': '2024-01-01 00:00:00.000Z',
        'expand': {
          'item': {'id': 'x'},
        },
      };

      expect(() => FeedItem.fromJson(json), throwsUnsupportedError);
    });

    test('type "list" reads the preview trails and counts all trails', () {
      final result = FeedItem.fromJson({
        'id': 'listlist-1',
        'actor': 'actor-1',
        'type': 'list',
        'created': '2024-01-01 00:00:00.000Z',
        'expand': {
          'item': {
            ..._minimalListJson(),
            'trails': ['a', 'b', 'c'],
            'preview_trails': [
              {
                'id': 'a',
                'name': 'First',
                'distance': 1200,
                'elevation_gain': 30.5,
                'photos': ['x.jpg'],
                'thumbnail': 0,
                'expand': {
                  'author': {'preferred_username': 'bob', 'domain': 'b.test'},
                },
              },
              {'id': 'b', 'name': 'Second'},
            ],
          },
        },
      }) as FeedItemList;

      expect(result.list.trailCount, 3);
      expect(result.previewTrails.map((t) => t.name), ['First', 'Second']);
      expect(result.previewTrails.first.distance, 1200);
      expect(result.previewTrails.first.authorUsername, 'bob');
      expect(result.previewTrails.first.authorDomain, 'b.test');
      expect(result.previewTrails.last.authorUsername, isNull);
    });

    test('type "summit_log" returns the log with its trail', () {
      final result = FeedItem.fromJson(_summitLogJson()) as FeedItemSummitLog;

      expect(result.log.id, 'log-1');
      expect(result.log.expand?.trail?.name, 'Test Trail');
    });
  });

  group('FeedItem.tryParse', () {
    test('returns a readable item', () {
      expect(FeedItem.tryParse(_summitLogJson()), isA<FeedItemSummitLog>());
    });

    test('returns null for an item the viewer may not read', () {
      expect(
        FeedItem.tryParse({..._summitLogJson(), 'expand': <String, dynamic>{}}),
        isNull,
      );
      expect(FeedItem.tryParse({..._summitLogJson()}..remove('expand')), isNull);
    });

    test('returns null for an unknown type and a malformed item', () {
      expect(FeedItem.tryParse({..._summitLogJson(), 'type': 'new'}), isNull);
      expect(FeedItem.tryParse({..._summitLogJson(), 'type': 'trail'}), isNull);
    });
  });
}
