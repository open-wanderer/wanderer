import 'package:wanderer/models/actor.dart';

/// What can be shared with other people.
enum ShareTarget {
  trail,
  list;

  /// Where the API keeps the shares of this kind.
  String get path => '/$name-share';
}

/// One person a trail or list is shared with.
class ObjectShare {
  final String id;
  final String actorId;

  /// Null when the server could not resolve the person.
  final Actor? actor;
  final bool canEdit;

  const ObjectShare({
    required this.id,
    required this.actorId,
    required this.actor,
    required this.canEdit,
  });

  factory ObjectShare.fromJson(Map<String, dynamic> json) {
    final actor = (json['expand'] as Map<String, dynamic>?)?['actor'];
    return ObjectShare(
      id: json['id'] as String,
      actorId: json['actor'] as String,
      actor: actor == null
          ? null
          : Actor.fromJson(actor as Map<String, dynamic>),
      canEdit: json['permission'] == 'edit',
    );
  }

  ObjectShare withPermission({required bool canEdit}) =>
      ObjectShare(id: id, actorId: actorId, actor: actor, canEdit: canEdit);
}
