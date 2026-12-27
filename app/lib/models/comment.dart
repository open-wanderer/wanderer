import 'package:freezed_annotation/freezed_annotation.dart';

import 'actor.dart';

part 'comment.freezed.dart';
part 'comment.g.dart';

@freezed
abstract class CommentExpand with _$CommentExpand {
  const factory CommentExpand({required Actor author}) = _CommentExpand;

  factory CommentExpand.fromJson(Map<String, dynamic> json) =>
      _$CommentExpandFromJson(json);
}

@freezed
abstract class Comment with _$Comment {
  const factory Comment({
    required String id,
    required String text,
    required String author,
    required String trail,
    required DateTime created,
    required DateTime updated,
    String? iri,
    CommentExpand? expand,
  }) = _Comment;

  /// Placeholder that sizes Skeletonizer's bones while real comments load
  /// (`AsyncLoader.mockData`). The literal strings are never visible.
  factory Comment.mock() => Comment(
    id: 'mock-comment-id',
    text: '',
    author: 'mock-actor-id',
    trail: '',
    created: DateTime(2024, 1, 1),
    updated: DateTime(2024, 1, 1),
    expand: CommentExpand(author: Actor.mock()),
  );

  factory Comment.fromJson(Map<String, dynamic> json) =>
      _$CommentFromJson(json);
}
