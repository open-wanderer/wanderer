import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/components/base/wanderer_error.dart';
import 'package:wanderer/components/base/wanderer_offline_state.dart';
import 'package:wanderer/components/notification/notification_tile.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/wanderer_notification.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/notification/notifications_provider.dart';
import 'package:wanderer/provider/notification/unread_notifications_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/paged_load_more.dart';
import 'package:wanderer/provider/toast_provider.dart';

/// The user's notifications. A tap marks one as read and opens what it is
/// about.
class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});

  @override
  ConsumerState<NotificationsScreen> createState() =>
      _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  bool _markingAll = false;

  @override
  void initState() {
    super.initState();
    // The badge may be older than the list that is loaded now.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _recount();
    });
  }

  String? get _actorId => ref.read(authProvider).value?.actorId;

  void _recount() {
    final actorId = _actorId;
    if (actorId != null) ref.invalidate(unreadNotificationsProvider(actorId));
  }

  Future<void> _refresh() async {
    _recount();
    try {
      ref.invalidate(notificationsProvider);
      await ref.read(notificationsProvider.future);
    } catch (_) {
      // Shown by build().
    }
  }

  void _open(WandererNotification notification) {
    unawaited(
      ref
          .read(notificationsProvider.notifier)
          .markAsRead(notification)
          .then(
            (_) {},
            onError: (Object e) {
              // It stays unread, which says enough: the user is elsewhere by now.
              debugPrint(
                'notifications: marking ${notification.id} failed: $e',
              );
            },
          ),
    );
    final location = notification.location;
    if (location != null) context.push(location);
  }

  Future<void> _markAll() async {
    final l10n = AppLocalizations.of(context)!;
    final toasts = ref.read(toastProvider.notifier);
    setState(() => _markingAll = true);
    try {
      await ref.read(notificationsProvider.notifier).markAllAsRead();
    } catch (e) {
      debugPrint('notifications: marking all failed: $e');
      toasts.add(
        ToastMessage(
          type: ToastType.error,
          icon: FontAwesomeIcons.xmark,
          text: l10n.error_marking_notifications,
        ),
      );
    } finally {
      if (mounted) setState(() => _markingAll = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final notifications = ref.watch(notificationsProvider);

    return Scaffold(
      appBar: AppBar(
        scrolledUnderElevation: 0,
        leading: const BackButton(),
        title: Text(l10n.notifications),
      ),
      body: notifications.when(
        skipLoadingOnReload: true,
        // A failed page or refresh keeps the entries already shown.
        skipError: true,
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => ref.watch(onlineStatusProvider)
            ? WandererError(err: error, stack: stack)
            : WandererOfflineState(
                title: l10n.offline_title,
                body: l10n.offline_notifications_body,
                retryLabel: l10n.offline_try_again,
                onRetry: () async {
                  final online = await ref
                      .read(onlineStatusProvider.notifier)
                      .refresh();
                  if (online && mounted) await _refresh();
                },
              ),
        data: (state) => _list(l10n, state),
      ),
    );
  }

  Widget _list(AppLocalizations l10n, NotificationsState state) {
    final actorId = ref.watch(authProvider).value?.actorId;
    final unread = actorId == null
        ? 0
        : ref.watch(unreadNotificationsProvider(actorId)).value ?? 0;
    final showMarkAll =
        _markingAll || unread > 0 || state.items.any((item) => !item.seen);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (showMarkAll)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: TextButton.icon(
              icon: _markingAll
                  ? const SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const FaIcon(FontAwesomeIcons.checkDouble, size: 14),
              label: Text(l10n.mark_all_as_read),
              onPressed: _markingAll ? null : _markAll,
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            color: Theme.of(context).colorScheme.onSurface,
            onRefresh: _refresh,
            child: NotificationListener<ScrollUpdateNotification>(
              onNotification: (scroll) {
                if (scroll.metrics.extentAfter < kPagedPrefetchExtent) {
                  ref.read(notificationsProvider.notifier).loadNextPage();
                }
                return false;
              },
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  if (state.items.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: _empty(l10n),
                    )
                  else
                    SliverList.builder(
                      itemCount: state.items.length + (state.hasMore ? 1 : 0),
                      itemBuilder: (context, index) {
                        if (index == state.items.length) {
                          return const Padding(
                            padding: EdgeInsets.symmetric(vertical: 16),
                            child: Center(child: CircularProgressIndicator()),
                          );
                        }
                        final notification = state.items[index];
                        return NotificationTile(
                          key: ValueKey(notification.id),
                          notification: notification,
                          onTap: () => _open(notification),
                        );
                      },
                    ),
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: MediaQuery.paddingOf(context).bottom,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _empty(AppLocalizations l10n) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      SvgPicture.asset(
        'assets/svgs/empty_state_notification_${Theme.of(context).brightness.name}.svg',
        height: 120,
      ),
      const SizedBox(height: 12),
      Text(
        l10n.no_notifications,
        style: TextStyle(color: Colors.grey.shade500),
      ),
    ],
  );
}
