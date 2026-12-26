import 'package:dio/dio.dart';
import 'package:wanderer/models/viewer_block.dart';

/// How many users one account can block, as the server enforces it.
const int kMaxBlocks = 2000;

final RegExp _recordId = RegExp(r'^[a-z0-9]{15}$');
final RegExp _createdStamp = RegExp(
  r'^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}Z$',
);

/// The filter for the page of `GET /block` after [last], or null when its
/// values do not have the shape the server writes. They end up inside a filter
/// expression, so nothing else is passed on.
String? blockCursorFilter(Object? last) {
  if (last is! Map) return null;
  final id = last['id'];
  final created = last['created'];
  if (id is! String || !_recordId.hasMatch(id)) return null;
  if (created is! String || !_createdStamp.hasMatch(created)) return null;
  return '(created < "$created" || (created = "$created" && id < "$id"))';
}

enum BlockOutcome {
  done,

  /// The account already blocks as many users as the server allows.
  limit,
  failed,

  /// The request was given up on, or the account that chose the action is not
  /// the signed-in one any more, so nothing was applied.
  superseded,
}

/// What a block request came to. [block] is the block the server created, and
/// only set when [outcome] is [BlockOutcome.done].
typedef BlockResult = ({BlockOutcome outcome, ViewerBlock? block});

/// Blocks and unblocks users for the signed-in account. It keeps no state: the
/// caller decides whether the account that chose the action is still the
/// signed-in one.
class BlockService {
  BlockService(this._dio);

  final Dio _dio;

  /// Blocks [actorId]. A request ended through [cancelToken] is superseded.
  Future<BlockResult> block(String actorId, {CancelToken? cancelToken}) async {
    try {
      final response = await _dio.put<dynamic>(
        '/block',
        data: {'blocked': actorId},
        cancelToken: cancelToken,
      );
      final data = response.data;
      final blockId = data is Map ? data['id'] : null;
      if (blockId is! String || blockId.isEmpty) {
        return (outcome: BlockOutcome.failed, block: null);
      }
      final created = data['created'];
      return (
        outcome: BlockOutcome.done,
        block: ViewerBlock(
          id: blockId,
          created: created is String ? created : '',
        ),
      );
    } catch (err) {
      if (_isCancelled(err)) {
        return (outcome: BlockOutcome.superseded, block: null);
      }
      return (
        outcome: _isLimit(err) ? BlockOutcome.limit : BlockOutcome.failed,
        block: null,
      );
    }
  }

  /// Lifts the block [blockId]. A block that is already gone counts as lifted.
  Future<BlockOutcome> unblock(
    String blockId, {
    CancelToken? cancelToken,
  }) async {
    if (blockId.isEmpty) return BlockOutcome.failed;
    try {
      await _dio.delete<dynamic>(
        '/block/${Uri.encodeComponent(blockId)}',
        cancelToken: cancelToken,
      );
      return BlockOutcome.done;
    } catch (err) {
      if (_isCancelled(err)) return BlockOutcome.superseded;
      return _isNotFound(err) ? BlockOutcome.done : BlockOutcome.failed;
    }
  }

  bool _isLimit(Object err) {
    if (err is! DioException) return false;
    final body = err.response?.data;
    if (err.response?.statusCode != 400 || body is! Map) return false;
    final data = body['data'];
    final blocked = data is Map ? data['blocked'] : null;
    return blocked is Map && blocked['code'] == 'block_limit';
  }

  bool _isCancelled(Object err) =>
      err is DioException && CancelToken.isCancel(err);

  bool _isNotFound(Object err) =>
      err is DioException && err.response?.statusCode == 404;
}
