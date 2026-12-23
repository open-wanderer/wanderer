import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/models/blocked_user.dart';
import 'package:wanderer/models/viewer_block.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';

part 'blocked_users_provider.g.dart';

/// How many users one account can block, as the server enforces it.
const int kMaxBlocks = 2000;

const int _pageSize = 1000;
const int _maxPages = 2;
const int _maxExtraRounds = 2;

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

  /// The account changed while the request ran, or was not the one that
  /// chose the action, so nothing was applied.
  superseded,
}

/// What a block request came to. [block] is the block the server created, and
/// only set when [outcome] is [BlockOutcome.done].
typedef BlockResult = ({BlockOutcome outcome, ViewerBlock? block});

class BlockedUsersState {
  /// The account this set belongs to. Null while nobody is signed in.
  final String? accountId;

  /// The blocked users, keyed by actor id.
  final Map<String, BlockedUser> byActorId;

  /// Whether the first load for this account has not ended yet. A refresh
  /// never sets it, so an open screen is never sent back to its skeleton.
  final bool isLoading;

  const BlockedUsersState({
    required this.accountId,
    this.byActorId = const {},
    this.isLoading = false,
  });

  bool contains(String? actorId) =>
      actorId != null && actorId.isNotEmpty && byActorId.containsKey(actorId);

  Set<String> get actorIds => byActorId.keys.toSet();

  BlockedUsersState _copy({
    Map<String, BlockedUser>? byActorId,
    bool? isLoading,
  }) => BlockedUsersState(
    accountId: accountId,
    byActorId: byActorId ?? this.byActorId,
    isLoading: isLoading ?? this.isLoading,
  );
}

/// The users the signed-in account blocked.
///
/// The server still answers requests for a blocked author's trail, list or
/// profile, so the app decides from this set what to show in their place.
/// Listeners compare the actor ids of the previous and the next state to see
/// what changed.
///
/// A notifier instance survives a rebuild, and `ref.mounted` is true again
/// afterwards, so the generation counter is what tells an answer meant for the
/// previous account from one for the current account.
@Riverpod(keepAlive: true)
class BlockedUsers extends _$BlockedUsers {
  int _generation = 0;

  /// Raised by every block and unblock that succeeded. A list that was
  /// requested before such a change is older than the set.
  int _changes = 0;
  Future<void>? _loading;

  @override
  BlockedUsersState build() {
    final accountId = ref.watch(authProvider.select((a) => a.value?.id));
    final generation = ++_generation;
    _changes = 0;
    _loading = null;

    if (accountId == null) return const BlockedUsersState(accountId: null);

    // Started after build() has returned, because the load writes `state`.
    scheduleMicrotask(() {
      if (!ref.mounted || generation != _generation) return;
      unawaited(_startLoading());
    });
    return BlockedUsersState(accountId: accountId, isLoading: true);
  }

  /// Reads the list from the server again. Does nothing when nobody is signed
  /// in, and joins a load that is already running. A failed read keeps the set
  /// as it is.
  Future<void> refresh() {
    if (state.accountId == null) return Future.value();
    return _startLoading();
  }

  Future<void> _startLoading() {
    final running = _loading;
    if (running != null) return running;

    final future = _load();
    _loading = future;
    unawaited(
      future.whenComplete(() {
        if (identical(_loading, future)) _loading = null;
      }),
    );
    return future;
  }

  Future<void> _load() async {
    final generation = _generation;

    for (var round = 0; round <= _maxExtraRounds; round++) {
      final changesBefore = _changes;
      final loaded = await _fetchAll();
      if (!ref.mounted || generation != _generation) return;

      if (loaded == null) break;
      if (changesBefore == _changes) {
        state = state._copy(byActorId: loaded, isLoading: false);
        return;
      }
    }

    if (state.isLoading) state = state._copy(isLoading: false);
  }

  /// All blocks of the account, newest first, or null when reading failed.
  Future<Map<String, BlockedUser>?> _fetchAll() async {
    try {
      final api = ref.read(apiProvider);
      final result = <String, BlockedUser>{};
      String? cursorFilter;

      for (var page = 0; page < _maxPages; page++) {
        final response = await api.get(
          '/block',
          queryParameters: {
            'page': 1,
            'perPage': _pageSize,
            'sort': '-created,-id',
            'expand': 'blocked',
            'filter': ?cursorFilter,
          },
          options: Options(receiveTimeout: const Duration(seconds: 8)),
        );

        final data = response.data;
        final items = data is Map ? data['items'] : null;
        if (items is! List) return null;

        for (final item in items) {
          if (item is! Map<String, dynamic>) continue;
          final row = BlockedUser.tryParse(item);
          if (row != null) result[row.actorId] = row;
        }

        if (items.length < _pageSize) break;
        cursorFilter = blockCursorFilter(items.last);
        if (cursorFilter == null) break;
      }
      return result;
    } catch (_) {
      debugPrint('blocked_users: reading the block list failed');
      return null;
    }
  }

  /// Blocks [actor] for the account [forAccount]. Sends nothing when that is
  /// not the signed-in account.
  Future<BlockResult> block(Actor actor, {required String forAccount}) async {
    if (state.accountId != forAccount) {
      return (outcome: BlockOutcome.superseded, block: null);
    }
    final generation = _generation;

    try {
      final response = await ref
          .read(apiProvider)
          .put('/block', data: {'blocked': actor.id});
      if (!ref.mounted || generation != _generation) {
        return (outcome: BlockOutcome.superseded, block: null);
      }

      final data = response.data;
      final blockId = data is Map ? data['id'] : null;
      if (blockId is! String || blockId.isEmpty) {
        return (outcome: BlockOutcome.failed, block: null);
      }
      final created = data['created'] is String
          ? data['created'] as String
          : '';

      _changes++;
      state = state._copy(
        byActorId: {
          ...state.byActorId,
          actor.id: BlockedUser.fromActor(
            actor,
            blockId: blockId,
            created: created,
          ),
        },
      );
      return (
        outcome: BlockOutcome.done,
        block: ViewerBlock(id: blockId, created: created),
      );
    } catch (err) {
      if (!ref.mounted || generation != _generation || _isCancelled(err)) {
        return (outcome: BlockOutcome.superseded, block: null);
      }
      debugPrint('blocked_users: blocking failed');
      return (
        outcome: _isLimit(err) ? BlockOutcome.limit : BlockOutcome.failed,
        block: null,
      );
    }
  }

  /// Lifts the block on [actorId] for the account [forAccount]. Sends nothing
  /// when that is not the signed-in account. A block that is already gone
  /// counts as lifted.
  ///
  /// [blockId] names the block record for a user the set does not know, for
  /// example because the set could not be loaded. The set's own record wins.
  Future<BlockOutcome> unblock(
    String actorId, {
    required String forAccount,
    String? blockId,
  }) async {
    if (state.accountId != forAccount) return BlockOutcome.superseded;
    final id = state.byActorId[actorId]?.blockId ?? blockId;
    if (id == null || id.isEmpty) return BlockOutcome.done;
    final generation = _generation;

    try {
      await ref.read(apiProvider).delete('/block/$id');
    } catch (err) {
      if (!ref.mounted || generation != _generation || _isCancelled(err)) {
        return BlockOutcome.superseded;
      }
      if (!_isNotFound(err)) {
        debugPrint('blocked_users: unblocking failed');
        return BlockOutcome.failed;
      }
    }
    if (!ref.mounted || generation != _generation) {
      return BlockOutcome.superseded;
    }

    _changes++;
    state = state._copy(byActorId: {...state.byActorId}..remove(actorId));
    return BlockOutcome.done;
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
