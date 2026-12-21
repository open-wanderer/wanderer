import 'package:wanderer/models/actor.dart';

/// One block the signed-in user created.
///
/// Only [blockId] and [actorId] are required. A suspended actor arrives from
/// the server without most of its fields, and such a row still has to be
/// listed and unblocked, so everything else falls back to an empty string.
class BlockedUser {
  /// Id of the block record, the one `DELETE /block/<id>` needs.
  final String blockId;

  /// Id of the blocked actor. Content is matched against this and never
  /// against a name, because two servers can have users with the same name.
  final String actorId;

  /// The server's `created` value as it came, for cursor paging.
  final String created;
  final String username;
  final String preferredUsername;
  final String domain;
  final String icon;

  const BlockedUser({
    required this.blockId,
    required this.actorId,
    this.created = '',
    this.username = '',
    this.preferredUsername = '',
    this.domain = '',
    this.icon = '',
  });

  BlockedUser.fromActor(
    Actor actor, {
    required String blockId,
    required String created,
  }) : this(
         blockId: blockId,
         actorId: actor.id,
         created: created,
         username: actor.username,
         preferredUsername: actor.preferredUsername,
         domain: actor.domain ?? '',
         icon: actor.icon ?? '',
       );

  /// When the block was created, or null when the server's value is unusable.
  DateTime? get createdAt {
    // The server writes `2026-12-21 15:23:25.419Z`.
    return DateTime.tryParse(created.replaceFirst(' ', 'T'));
  }

  /// Reads one row of `GET /block?expand=blocked`. Null when the row has no
  /// block id or no blocked actor id.
  static BlockedUser? tryParse(Map<String, dynamic> json) {
    final blockId = json['id'];
    final actorId = json['blocked'];
    if (blockId is! String || blockId.isEmpty) return null;
    if (actorId is! String || actorId.isEmpty) return null;

    final expand = json['expand'];
    final blocked = expand is Map ? expand['blocked'] : null;
    String text(String key) {
      final value = blocked is Map ? blocked[key] : null;
      return value is String ? value : '';
    }

    final created = json['created'];
    return BlockedUser(
      blockId: blockId,
      actorId: actorId,
      created: created is String ? created : '',
      username: text('username'),
      preferredUsername: text('preferred_username'),
      domain: text('domain'),
      icon: text('icon'),
    );
  }
}
