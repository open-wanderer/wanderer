import 'package:wanderer/models/list.dart';
import 'package:wanderer/models/viewer_block.dart';

/// What a screen for one author's content shows.
enum BlockedView {
  /// The content itself.
  content,

  /// The notice that the author is blocked.
  notice,
}

/// Decides from the record the server answered whether a screen shows the
/// content of [authorId] or the notice in its place.
///
/// The record carries [viewerBlock] only when the viewer blocked its author, so
/// the answer alone decides and nothing is awaited. Content the viewer wrote,
/// content on this device ([isDownloaded]) and content the viewer asked to see
/// ([isRevealed]) are shown whatever the record says.
BlockedView blockedViewOf({
  required ViewerBlock? viewerBlock,
  required String? authorId,
  required String? ownActorId,
  required bool isRevealed,
  required bool isDownloaded,
}) {
  if (viewerBlock == null || authorId == null || authorId.isEmpty) {
    return BlockedView.content;
  }
  if (authorId == ownActorId || isDownloaded || isRevealed) {
    return BlockedView.content;
  }
  return BlockedView.notice;
}

/// The actor id a route carries in its `extra` for a screen that shows a
/// blocked user's items the viewer chose to see. Anything else, including a
/// missing `extra`, means nothing is revealed.
String? revealedActorIdOf(Object? extra) => extra is String ? extra : null;

/// The list a route carries in its `extra` for the full-screen map of a blocked
/// user's list the viewer chose to see. Anything else means nothing is
/// revealed.
WandererList? revealedListOf(Object? extra) =>
    extra is WandererList ? extra : null;
