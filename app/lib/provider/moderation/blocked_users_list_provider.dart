import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/models/blocked_user.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/moderation/content_refresh_provider.dart';
import 'package:wanderer/provider/paged_load_more.dart';
import 'package:wanderer/services/block_service.dart';

part 'blocked_users_list_provider.g.dart';

const int _pageSize = 30;

/// A failed page is shown with a button to try again, so nothing retries it
/// behind the user's back.
Duration? blockedUsersListRetry(int retryCount, Object error) => null;

/// The rows of the blocked users screen.
///
/// [cursor] belongs to the last row the server sent, whether or not that row
/// is shown, so removing rows never moves the start of the next page.
class BlockedUsersListState implements PagedState {
  final List<BlockedUser> users;

  /// The filter that selects the page after the last one loaded, or null when
  /// there is no further page.
  final String? cursor;
  final bool isLoadingMore;

  @override
  final int page;

  const BlockedUsersListState({
    required this.users,
    this.cursor,
    this.isLoadingMore = false,
    this.page = 1,
  });

  factory BlockedUsersListState.mock() => BlockedUsersListState(
    users: [
      for (var i = 0; i < 6; i++)
        BlockedUser(
          blockId: 'mock$i',
          actorId: 'mock$i',
          created: '2024-01-01 00:00:00.000Z',
          username: 'Blocked user',
          preferredUsername: 'blocked',
          domain: 'example.com',
        ),
    ],
  );

  @override
  bool get hasMore => cursor != null;

  @override
  int get totalPages => hasMore ? page + 1 : page;

  BlockedUsersListState copyWith({
    List<BlockedUser>? users,
    String? cursor,
    bool? isLoadingMore,
    int? page,
    bool clearCursor = false,
  }) => BlockedUsersListState(
    users: users ?? this.users,
    cursor: clearCursor ? null : (cursor ?? this.cursor),
    isLoadingMore: isLoadingMore ?? this.isLoadingMore,
    page: page ?? this.page,
  );
}

/// The users the signed-in account blocked, newest block first, page by page.
///
/// The list opens with the first page. After a block or unblock made anywhere
/// in the app, the pages it holds are loaded again.
@Riverpod(retry: blockedUsersListRetry)
class BlockedUsersList extends _$BlockedUsersList
    with PagedLoadMore<BlockedUsersListState> {
  /// Actors removed since the list was built. A page that was requested
  /// before the removal can still contain them.
  final Set<String> _removed = {};

  /// Whether a block or unblock made from a row of this list is running. Its
  /// refresh signal does not load the list again, because the row is dropped
  /// in place.
  bool _ownChange = false;

  @override
  Future<BlockedUsersListState> build() async {
    resetPaging();
    _removed.clear();

    final accountId = ref.watch(authProvider.select((a) => a.value?.id));
    ref.listen(contentRefreshProvider, (_, _) {
      if (_ownChange) {
        ignoreRefresh();
      } else {
        ref.invalidateSelf();
      }
    });

    if (accountId == null) return const BlockedUsersListState(users: []);
    return buildPages((_) => _fetchPage(null, 1));
  }

  @override
  Future<BlockedUsersListState> appendPage(
    BlockedUsersListState current,
    int nextPage,
  ) async {
    final fetched = await _fetchPage(current.cursor, nextPage);
    return fetched.copyWith(
      users: _withoutRemoved([...current.users, ...fetched.users]),
    );
  }

  @override
  BlockedUsersListState withLoadingMore(
    BlockedUsersListState current,
    bool value,
  ) => current.copyWith(isLoadingMore: value);

  /// Runs [change], which lifts the block of a row of this list. The refresh
  /// signal it raises does not load the list again.
  Future<T> ownChange<T>(Future<T> Function() change) async {
    _ownChange = true;
    try {
      return await change();
    } finally {
      _ownChange = false;
    }
  }

  /// Drops the rows of [actorIds], also from pages that are still on their way.
  void remove(Set<String> actorIds) {
    _removed.addAll(actorIds);
    final current = state.value;
    if (current == null) return;

    // A failed page shows as an error, which this write ends: the next scroll
    // asks for the page again.
    state = AsyncData(
      current.copyWith(
        users: _withoutRemoved(current.users),
        isLoadingMore: state.hasError ? false : current.isLoadingMore,
      ),
    );
  }

  List<BlockedUser> _withoutRemoved(List<BlockedUser> users) =>
      users.where((user) => !_removed.contains(user.actorId)).toList();

  Future<BlockedUsersListState> _fetchPage(String? cursor, int page) async {
    final response = await ref
        .read(apiProvider)
        .get(
          '/block',
          queryParameters: {
            'page': 1,
            'perPage': _pageSize,
            'sort': '-created,-id',
            'expand': 'blocked',
            'filter': ?cursor,
          },
        );

    final data = response.data;
    final items = data is Map ? data['items'] : null;
    if (items is! List) {
      throw const FormatException('The block list has no items.');
    }

    final users = <BlockedUser>[];
    for (final item in items) {
      if (item is! Map<String, dynamic>) continue;
      final user = BlockedUser.tryParse(item);
      if (user == null || user.preferredUsername.isEmpty) continue;
      users.add(user);
    }

    final next = items.length < _pageSize
        ? null
        : blockCursorFilter(items.last);
    if (items.length >= _pageSize && next == null) {
      debugPrint('blocked_users_list: the last row has no usable cursor');
    }
    return BlockedUsersListState(
      users: _withoutRemoved(users),
      cursor: next,
      page: page,
    );
  }
}
