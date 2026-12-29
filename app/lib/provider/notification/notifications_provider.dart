import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/models/wanderer_notification.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/notification/unread_notifications_provider.dart';
import 'package:wanderer/provider/paged_load_more.dart';

part 'notifications_provider.g.dart';

class NotificationsState implements PagedState {
  final List<WandererNotification> items;
  @override
  final int page;
  @override
  final int totalPages;

  const NotificationsState({
    required this.items,
    required this.page,
    required this.totalPages,
  });

  @override
  bool get hasMore => page < totalPages;
}

/// The signed-in user's notifications, newest first.
@riverpod
class Notifications extends _$Notifications
    with PagedLoadMore<NotificationsState> {
  static const _perPage = 20;

  /// How many notifications are marked at once: the server only takes them
  /// one by one.
  static const _markBatch = 5;

  /// Marked as read here. Kept apart from the list, so that a page or refresh
  /// already on its way does not bring them back as unread.
  final Set<String> _read = {};

  String? _actorId;

  @override
  Future<NotificationsState> build() async {
    resetPaging();
    // Watched before the first await, so that a new account starts over.
    final actorId = ref.watch(
      authProvider.selectAsync((user) => user?.actorId),
    );
    return _fetchPage(_actorId = await actorId, 1);
  }

  @override
  Future<NotificationsState> appendPage(
    NotificationsState current,
    int nextPage,
  ) async {
    final next = await _fetchPage(_actorId, nextPage);
    // A new notification shifts the pages, which repeats an entry.
    final known = {for (final item in current.items) item.id};
    return NotificationsState(
      items: _withRead([
        ...current.items,
        ...next.items.where((item) => !known.contains(item.id)),
      ]),
      page: next.page,
      totalPages: next.totalPages,
    );
  }

  /// Throws when the server refuses; the notification is then unread again.
  Future<void> markAsRead(WandererNotification notification) async {
    if (notification.seen) return;
    // The screen may close before the server has answered.
    final link = ref.keepAlive();
    _read.add(notification.id);
    _publish();
    try {
      await _post(notification.id);
    } catch (_) {
      _read.remove(notification.id);
      _publish(unread: {notification.id});
      rethrow;
    } finally {
      _recount();
      link.close();
    }
  }

  /// Marks all unread notifications, not only the loaded ones. Throws when
  /// the server refuses one; those marked until then stay read.
  Future<void> markAllAsRead() async {
    final actorId = _actorId;
    if (actorId == null) return;
    // The screen may close before all are marked.
    final link = ref.keepAlive();
    try {
      final response = await ref
          .read(apiProvider)
          .get(
            '/notification',
            queryParameters: {
              'filter': "recipient='$actorId'&&seen=false",
              'perPage': -1,
            },
          );
      final ids = [
        for (final item in response.data['items'] as List<dynamic>)
          item['id'] as String,
      ];
      for (var i = 0; i < ids.length; i += _markBatch) {
        final batch = ids.skip(i).take(_markBatch).toList();
        await Future.wait(batch.map(_post));
        _read.addAll(batch);
        _publish();
      }
    } finally {
      _recount();
      link.close();
    }
  }

  Future<void> _post(String id) =>
      ref.read(apiProvider).post('/notification/$id', data: {'seen': true});

  void _recount() {
    final actorId = _actorId;
    if (ref.mounted && actorId != null) {
      ref.invalidate(unreadNotificationsProvider(actorId));
    }
  }

  void _publish({Set<String> unread = const {}}) {
    if (!ref.mounted) return;
    final current = state.value;
    if (current == null) return;
    state = AsyncData(
      NotificationsState(
        items: _withRead([
          for (final item in current.items)
            unread.contains(item.id) ? item.copyWith(seen: false) : item,
        ]),
        page: current.page,
        totalPages: current.totalPages,
      ),
    );
  }

  List<WandererNotification> _withRead(List<WandererNotification> items) => [
    for (final item in items)
      _read.contains(item.id) ? item.copyWith(seen: true) : item,
  ];

  Future<NotificationsState> _fetchPage(String? actorId, int page) async {
    if (actorId == null) {
      return const NotificationsState(items: [], page: 1, totalPages: 1);
    }
    final response = await ref
        .read(apiProvider)
        .get(
          '/notification',
          queryParameters: {
            'filter': "recipient='$actorId'",
            'sort': '-created',
            'expand': 'author',
            'page': page,
            'perPage': _perPage,
          },
        );
    final List<dynamic> items = response.data['items'] ?? const [];
    return NotificationsState(
      items: _withRead([
        for (final item in items) WandererNotification.fromJson(item),
      ]),
      page: page,
      totalPages: response.data['totalPages'] ?? 1,
    );
  }
}
