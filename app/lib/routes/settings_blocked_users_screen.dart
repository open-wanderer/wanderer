import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:skeletonizer/skeletonizer.dart';
import 'package:wanderer/actions/block_user.dart';
import 'package:wanderer/components/async_loader.dart';
import 'package:wanderer/components/base/actor_avatar.dart';
import 'package:wanderer/components/base/wanderer_empty_state.dart';
import 'package:wanderer/components/base/wanderer_offline_state.dart';
import 'package:wanderer/components/moderation/item_focus_nodes.dart';
import 'package:wanderer/components/settings/settings_offline_banner.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/blocked_user.dart';
import 'package:wanderer/provider/moderation/blocked_users_list_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/paged_load_more.dart';
import 'package:wanderer/util/format.dart';

/// Below this width, or with text larger than [_wideTextScale], the Unblock
/// button moves under the text so a long handle keeps its room.
const double _wideLayoutWidth = 360;
const double _wideTextScale = 1.3;

/// The users the account blocked, with a button to unblock each of them.
class SettingsBlockedUsersScreen extends ConsumerStatefulWidget {
  const SettingsBlockedUsersScreen({super.key});

  @override
  ConsumerState<SettingsBlockedUsersScreen> createState() =>
      _SettingsBlockedUsersScreenState();
}

class _SettingsBlockedUsersScreenState
    extends ConsumerState<SettingsBlockedUsersScreen> {
  final ScrollController _scrollController = ScrollController();
  final ItemFocusNodes _rowFocus = ItemFocusNodes();
  final FocusNode _emptyTitleFocus = FocusNode(debugLabel: 'blocked empty');

  /// Actors whose Unblock request is running.
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _rowFocus.dispose();
    _emptyTitleFocus.dispose();
    super.dispose();
  }

  void _loadNextPageIfPossible() {
    final list = ref.read(blockedUsersListProvider);
    if (list.value?.hasMore != true || list.isLoading || list.hasError) return;
    ref.read(blockedUsersListProvider.notifier).loadNextPage();
  }

  void _onScroll() {
    final position = _scrollController.position;
    if (!position.hasContentDimensions) return;
    if (position.extentAfter < kPagedPrefetchExtent) _loadNextPageIfPossible();
  }

  /// Loads the next page when the rows do not reach far enough below the
  /// viewport for a scroll to ever ask for it.
  void _loadOnWhenShort() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final position = _scrollController.position;
      if (position.hasContentDimensions &&
          position.extentAfter < kPagedPrefetchExtent) {
        _loadNextPageIfPossible();
      }
    });
  }

  Future<void> _reload() async {
    ref.invalidate(blockedUsersListProvider);
    try {
      await ref.read(blockedUsersListProvider.future);
    } catch (_) {
      // The screen shows the failure.
    }
  }

  Future<void> _unblock(BlockedUser user, List<String> before) async {
    if (_busy.contains(user.actorId)) return;
    final origin = before.indexOf(user.actorId);
    setState(() => _busy.add(user.actorId));

    final notifier = ref.read(blockedUsersListProvider.notifier);
    final done = await notifier.ownChange(
      () => unblockUser(
        context,
        ref,
        actorId: user.actorId,
        acct: _handle(user),
        blockId: user.blockId,
      ),
    );
    if (!mounted) return;
    setState(() => _busy.remove(user.actorId));
    if (!done) return;

    notifier.remove({user.actorId});
    final after = [
      for (final remaining
          in ref.read(blockedUsersListProvider).value?.users ??
              const <BlockedUser>[])
        remaining.actorId,
    ];
    final target = focusTargetAfterRemoval(
      before,
      origin,
      after,
      hasTrigger: (_) => true,
    );
    focusAfterFrame(
      () => target == null ? _emptyTitleFocus : _rowFocus.of(target),
    );
  }

  String _handle(BlockedUser user) =>
      actorHandle(user.preferredUsername, user.domain);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final list = ref.watch(blockedUsersListProvider);
    final isOnline = ref.watch(onlineStatusProvider);

    ref.listen(blockedUsersListProvider, (_, next) {
      if (next.hasValue && !next.hasError) _loadOnWhenShort();
    });
    ref.listen(onlineStatusProvider, (previous, online) {
      if (!online || previous != false) return;
      final current = ref.read(blockedUsersListProvider);
      if (current.value == null && current.hasError && !current.isLoading) {
        ref.invalidate(blockedUsersListProvider);
      }
    });

    final loaded = list.value;
    final Widget body;
    if (loaded == null && !list.isLoading) {
      body = _failedFirstPage(l10n, isOnline);
    } else {
      final shown = loaded == null
          ? const AsyncLoading<BlockedUsersListState>()
          : AsyncData(loaded);
      body = AsyncLoader<BlockedUsersListState>(
        asyncValue: shown,
        mockData: BlockedUsersListState.mock(),
        builder: (state) => _content(
          l10n,
          state,
          isOnline: isOnline,
          failedPage: loaded != null && list.hasError,
          live: loaded != null,
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        scrolledUnderElevation: 0,
        leading: BackButton(onPressed: () => context.pop()),
        title: Text(l10n.blocked_users),
      ),
      body: Column(
        children: [
          const SettingsOfflineBanner(),
          Expanded(child: body),
        ],
      ),
    );
  }

  Widget _failedFirstPage(AppLocalizations l10n, bool isOnline) {
    if (!isOnline) {
      return WandererOfflineState(
        title: l10n.offline_title,
        body: l10n.offline_blocked_users_body,
        retryLabel: l10n.offline_try_again,
        onRetry: () async {
          final online = await ref
              .read(onlineStatusProvider.notifier)
              .refresh();
          if (online) ref.invalidate(blockedUsersListProvider);
        },
      );
    }
    return WandererOfflineState(
      icon: FontAwesomeIcons.circleExclamation,
      title: l10n.error_loading_blocked_users,
      body: '',
      retryLabel: l10n.offline_try_again,
      onRetry: () async => ref.invalidate(blockedUsersListProvider),
    );
  }

  Widget _content(
    AppLocalizations l10n,
    BlockedUsersListState state, {
    required bool isOnline,
    required bool failedPage,
    required bool live,
  }) {
    final description = Padding(
      padding: const EdgeInsets.all(16),
      child: Text(
        l10n.blocked_users_description,
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );

    final users = state.users;
    _rowFocus.keepOnly(users.map((user) => user.actorId));

    // Nothing is left to show and the next page could not be loaded: an
    // error, not a spinner that never ends.
    if (live && users.isEmpty && state.hasMore && failedPage) {
      return _failedNextPageOnly(l10n);
    }

    if (live && users.isEmpty && !state.hasMore) {
      return Column(
        children: [
          description,
          Expanded(
            child: RefreshIndicator(
              color: Theme.of(context).colorScheme.onSurface,
              onRefresh: _reload,
              child: WandererEmptyState(
                icon: FontAwesomeIcons.userSlash,
                title: l10n.blocked_users_empty,
                body: l10n.blocked_users_empty_hint,
                titleFocusNode: _emptyTitleFocus,
              ),
            ),
          ),
        ],
      );
    }

    final ids = [for (final user in users) user.actorId];
    final showsFooter =
        live &&
        state.hasMore &&
        (failedPage || state.isLoadingMore || users.isEmpty);
    return RefreshIndicator(
      color: Theme.of(context).colorScheme.onSurface,
      onRefresh: _reload,
      child: ListView.builder(
        // Not on the skeleton: it is on screen next to the real list while
        // they cross-fade, and a controller on two lists throws.
        controller: live ? _scrollController : null,
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: users.length + 1 + (showsFooter ? 1 : 0),
        itemBuilder: (context, index) {
          if (index == 0) return description;
          if (index == users.length + 1) {
            return failedPage
                ? _FailedPageLine(
                    onRetry: () => ref
                        .read(blockedUsersListProvider.notifier)
                        .loadNextPage(),
                  )
                : const _PagingSpinner();
          }
          final user = users[index - 1];
          return _BlockedUserTile(
            key: ValueKey(user.actorId),
            user: user,
            handle: _handle(user),
            busy: _busy.contains(user.actorId),
            focusNode: _rowFocus.of(user.actorId),
            onOpen: isOnline
                ? () => context.push('/profile/${_handle(user)}')
                : null,
            onUnblock: () => _unblock(user, ids),
          );
        },
      ),
    );
  }

  Widget _failedNextPageOnly(AppLocalizations l10n) => WandererOfflineState(
    icon: FontAwesomeIcons.circleExclamation,
    title: l10n.error_loading_blocked_users,
    body: '',
    retryLabel: l10n.offline_try_again,
    onRetry: () => ref.read(blockedUsersListProvider.notifier).loadNextPage(),
  );
}

class _PagingSpinner extends StatelessWidget {
  const _PagingSpinner();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(vertical: 16),
    child: Center(
      child: SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator(strokeWidth: 3),
      ),
    ),
  );
}

class _FailedPageLine extends StatelessWidget {
  final VoidCallback onRetry;

  const _FailedPageLine({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        children: [
          Text(
            l10n.error_loading_more_blocked_users,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
            onPressed: onRetry,
            child: Text(l10n.offline_try_again),
          ),
        ],
      ),
    );
  }
}

class _BlockedUserTile extends StatelessWidget {
  final BlockedUser user;
  final String handle;
  final bool busy;
  final FocusNode focusNode;

  /// Null while offline, so the row is inert.
  final VoidCallback? onOpen;
  final VoidCallback onUnblock;

  const _BlockedUserTile({
    super.key,
    required this.user,
    required this.handle,
    required this.busy,
    required this.focusNode,
    required this.onOpen,
    required this.onUnblock,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final secondary = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
    );
    final locale = Localizations.localeOf(context).toString();
    final createdAt = user.createdAt?.toLocal();
    final name = user.username.isNotEmpty ? user.username : handle;

    final details = InkWell(
      onTap: onOpen,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Skeleton.replace(
            replacement: const Bone.circle(size: 44),
            child: ActorAvatar(
              actorId: user.actorId,
              imageUrl: user.icon.isEmpty ? null : user.icon,
              nameSeed: user.preferredUsername,
              radius: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (name != handle) Text(handle, style: secondary),
                if (createdAt != null)
                  Text(
                    l10n.blocked_on(dateFormatYMMMMd(locale).format(createdAt)),
                    style: secondary,
                  ),
              ],
            ),
          ),
        ],
      ),
    );

    final button = OutlinedButton(
      focusNode: focusNode,
      onPressed: busy ? null : onUnblock,
      style: OutlinedButton.styleFrom(
        foregroundColor: theme.colorScheme.onSurface,
        minimumSize: const Size(0, 48),
        side: BorderSide(
          color: theme.brightness == Brightness.light
              ? theme.colorScheme.primary
              : theme.colorScheme.outlineVariant,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      child: busy
          ? Semantics(
              label: l10n.unblock_user_label(handle),
              child: const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 3),
              ),
            )
          : Text(
              l10n.unblock_user,
              semanticsLabel: l10n.unblock_user_label(handle),
              textAlign: TextAlign.center,
            ),
    );

    final mediaQuery = MediaQuery.of(context);
    final stacked =
        mediaQuery.size.width < _wideLayoutWidth ||
        mediaQuery.textScaler.scale(100) / 100 > _wideTextScale;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: stacked
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    details,
                    // Level with the text, past the avatar and its gap.
                    Padding(
                      padding: const EdgeInsets.only(left: 56, top: 8),
                      child: button,
                    ),
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(child: details),
                    const SizedBox(width: 12),
                    button,
                  ],
                ),
        ),
        const Divider(height: 1, thickness: 0.5),
      ],
    );
  }
}
