import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/models/comment.dart';
import 'package:wanderer/models/list_result.dart';
import 'package:wanderer/provider/api_provider.dart';

part 'comment_provider.g.dart';

@riverpod
class CommentNotifier extends _$CommentNotifier {
  @override
  FutureOr<List<Comment>> build(String trailId) async {
    try {
      final api = ref.watch(apiProvider);

      final response = await api.get(
        "/trail/$trailId/comment",
        queryParameters: {"expand": "author", "sort": "-created"},
      );

      if (response.data == null) {
        throw Exception("No comment data received from server");
      }

      ListResult<Comment> commentListResult = ListResult.fromJson(
        response.data,
        (json) => Comment.fromJson(json as Map<String, dynamic>),
      );

      return commentListResult.items;
    } catch (e) {
      throw Exception('Failed to fetch comments: $e');
    }
  }

  /// Posts [text] (HTML) as [actorId] and puts the new comment on top of the
  /// list. Throws when the server refuses it or cannot be reached.
  Future<void> create({required String text, required String actorId}) async {
    final response = await ref
        .read(apiProvider)
        .put(
          "/comment",
          queryParameters: {"expand": "author"},
          data: {"text": text, "author": actorId, "trail": trailId},
        );
    final created = Comment.fromJson(response.data as Map<String, dynamic>);

    _updateList((comments) => [created, ...comments]);
  }

  /// Replaces the text of [comment]. Throws when the server refuses it or
  /// cannot be reached.
  Future<void> edit(Comment comment, String text) async {
    final response = await ref
        .read(apiProvider)
        .post(
          "/comment/${comment.id}",
          queryParameters: {"expand": "author"},
          data: {"text": text},
        );
    final updated = Comment.fromJson(response.data as Map<String, dynamic>);

    _updateList(
      (comments) => [
        for (final c in comments) c.id == updated.id ? updated : c,
      ],
    );
  }

  /// Deletes [comment]. Throws when the server refuses it or cannot be reached.
  Future<void> delete(Comment comment) async {
    await ref.read(apiProvider).delete("/comment/${comment.id}");

    _updateList(
      (comments) => comments.where((c) => c.id != comment.id).toList(),
    );
  }

  /// The provider is disposed when the comments tab closes, which can happen
  /// while a request is still running.
  void _updateList(List<Comment> Function(List<Comment> comments) change) {
    if (!ref.mounted) return;
    final comments = state.value;
    if (comments == null) {
      ref.invalidateSelf();
    } else {
      state = AsyncData(change(comments));
    }
  }
}
