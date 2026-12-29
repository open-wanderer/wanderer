import 'package:flutter/foundation.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:wanderer/models/list.dart';
import 'package:wanderer/models/record.dart';
import 'package:wanderer/models/summit_log.dart';
import 'package:wanderer/models/trail.dart';

part 'feed_item.freezed.dart';

/// One of the first trails of a list in the feed. The server sends only the
/// few fields a preview shows, so this is not a [Trail].
class ListPreviewTrail with RecordFunctions {
  @override
  final String id;
  @override
  final String collectionId = 'trails';
  final String name;
  final double distance;
  final double elevationGain;
  final List<String> photos;
  final int thumbnail;

  /// The author's username and domain, null when the server left them out.
  final String? authorUsername;
  final String? authorDomain;

  const ListPreviewTrail({
    required this.id,
    required this.name,
    this.distance = 0,
    this.elevationGain = 0,
    this.photos = const [],
    this.thumbnail = 0,
    this.authorUsername,
    this.authorDomain,
  });

  factory ListPreviewTrail.fromJson(Map<String, dynamic> json) {
    final expand = json['expand'];
    final author = expand is Map ? expand['author'] : null;
    return ListPreviewTrail(
      id: json['id'] as String,
      name: json['name'] as String? ?? '',
      distance: (json['distance'] as num?)?.toDouble() ?? 0,
      elevationGain: (json['elevation_gain'] as num?)?.toDouble() ?? 0,
      photos: [...?(json['photos'] as List?)?.cast<String>()],
      thumbnail: (json['thumbnail'] as num?)?.toInt() ?? 0,
      authorUsername: author is Map
          ? author['preferred_username'] as String?
          : null,
      authorDomain: author is Map ? author['domain'] as String? : null,
    );
  }
}

// Freezed 3.x sealed class — Dart 3 pattern matching applies.
// fromJson is hand-written (dispatch on 'type' field); no @JsonSerializable,
// so no .g.dart part directive is needed.
@freezed
sealed class FeedItem with _$FeedItem {
  const factory FeedItem.trail({
    required String id,
    required String actor,
    required String type,
    required String created,
    required Trail trail,
  }) = FeedItemTrail;

  const factory FeedItem.list({
    required String id,
    required String actor,
    required String type,
    required String created,
    required WandererList list,
    @Default([]) List<ListPreviewTrail> previewTrails,
  }) = FeedItemList;

  const factory FeedItem.summitLog({
    required String id,
    required String actor,
    required String type,
    required String created,
    required SummitLog log,
  }) = FeedItemSummitLog;

  factory FeedItem.mock() => FeedItem.trail(
    id: 'mock-feed-id',
    actor: 'mock-actor-id',
    type: 'trail',
    created: '2024-01-01 00:00:00.000Z',
    trail: Trail(
      id: 'mock-trail-id',
      name: 'Mock Trail Name',
      created: DateTime(2024, 1, 1),
      updated: DateTime(2024, 1, 1),
      distance: 8000,
      elevationGain: 350,
      elevationLoss: 350,
      duration: 120,
    ),
  );

  /// The item for [json], or null when it cannot be shown: the feed keeps
  /// entries whose item the viewer may no longer read, without the item, and a
  /// newer server may send types this app does not know. One such entry must
  /// not take the rest of the page with it.
  static FeedItem? tryParse(Map<String, dynamic> json) {
    final expand = json['expand'];
    if (expand is! Map || expand['item'] == null) return null;
    try {
      return FeedItem.fromJson(json);
    } catch (e) {
      debugPrint('FeedItem: skipped entry "${json['id']}": $e');
      return null;
    }
  }

  // Hand-written dispatch on 'type'. Throws for an absent item or an unknown
  // type; [tryParse] is the lenient variant.
  factory FeedItem.fromJson(Map<String, dynamic> json) {
    final type = json['type'] as String?;
    final expandRaw = json['expand'];
    final expand = (expandRaw is Map)
        ? expandRaw.cast<String, dynamic>()
        : <String, dynamic>{};
    final item = expand['item'] as Map<String, dynamic>?;

    if (item == null) {
      throw FormatException(
        'FeedItem.fromJson: expand.item is absent for type "$type".',
      );
    }

    return switch (type) {
      'trail' => FeedItem.trail(
        id: json['id'] as String,
        actor: json['actor'] as String,
        type: type!, // type is narrowed to non-null by the switch arm
        created: json['created'] as String,
        trail: Trail.fromJson(item),
      ),
      'list' => FeedItem.list(
        id: json['id'] as String,
        actor: json['actor'] as String,
        type: type!, // type is narrowed to non-null by the switch arm
        created: json['created'] as String,
        list: WandererList.fromJson(item),
        previewTrails: [
          for (final trail in item['preview_trails'] as List? ?? const [])
            ListPreviewTrail.fromJson(trail as Map<String, dynamic>),
        ],
      ),
      'summit_log' => FeedItem.summitLog(
        id: json['id'] as String,
        actor: json['actor'] as String,
        type: type!, // type is narrowed to non-null by the switch arm
        created: json['created'] as String,
        log: SummitLog.fromJson(item),
      ),
      _ => throw UnsupportedError('Unsupported feed item type: $type'),
    };
  }
}
