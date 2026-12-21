import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/components/async_loader.dart';
import 'package:wanderer/components/base/wanderer_offline_state.dart';
import 'package:wanderer/components/list/list_card.dart';
import 'package:wanderer/components/list/list_quick_filter_bar.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/provider/list/list_filter_provider.dart';
import 'package:wanderer/provider/list/list_search_provider.dart';
import 'package:wanderer/provider/moderation/block_set_change.dart';
import 'package:wanderer/provider/moderation/blocked_users_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/paged_load_more.dart';
import 'package:wanderer/util/moderation/blocked_content.dart';

class ListScreen extends ConsumerStatefulWidget {
  const ListScreen({super.key});

  @override
  ConsumerState<ListScreen> createState() => _ListScreenState();
}

class _ListScreenState extends ConsumerState<ListScreen> {
  final _searchController = TextEditingController();
  final _scrollController = ScrollController();

  /// Set when the block set changed, until the list loads without an error or
  /// the user asks for a reload. While it is set, a failed reload leaves the
  /// rows that are already there on screen.
  bool _keepRowsOnError = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _loadNextPage() {
    final state = ref.read(listSearchProvider);
    if (state.value?.hasMore == true && !state.isLoading && !state.hasError) {
      ref.read(listSearchProvider.notifier).loadNextPage();
    }
  }

  void _onScroll() {
    final pos = _scrollController.position;
    if (!pos.hasContentDimensions) return;
    if (pos.maxScrollExtent <= 0) return;
    if (pos.extentAfter < kPagedPrefetchExtent) _loadNextPage();
  }

  /// Rows of blocked users are left out, so a page can end up showing less
  /// than the screen holds. Loads on until it is full or the pages run out.
  void _checkFillsViewport() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final positions = _scrollController.positions.length;
      // Two lists share the controller while the skeleton fades into the rows.
      if (positions > 1) return _checkFillsViewport();
      if (positions == 0) return;
      final pos = _scrollController.position;
      if (pos.hasContentDimensions && pos.maxScrollExtent <= 0) {
        _loadNextPage();
      }
    });
  }

  void _onQueryChanged(String value) {
    _keepRowsOnError = false;
    ref
        .read(listFilterProvider('lists').notifier)
        .updateFilter((f) => f.copyWith(q: value));
    ref.invalidate(listSearchProvider);
  }

  Future<void> _retryOnline() async {
    final online = await ref.read(onlineStatusProvider.notifier).refresh();
    if (!online) return;
    _keepRowsOnError = false;
    ref.invalidate(listSearchProvider);
  }

  @override
  Widget build(BuildContext context) {
    final searchState = ref.watch(listSearchProvider);
    final blocks = ref.watch(blockedUsersProvider);
    final isOnline = ref.watch(onlineStatusProvider);
    final l10n = AppLocalizations.of(context)!;

    ref.listen(blockedUsersProvider, (previous, next) {
      if (blockSetChange(previous, next) != null) _keepRowsOnError = true;
    });
    ref.listen(listSearchProvider, (_, next) {
      if (!next.hasValue) return;
      if (!next.hasError && !next.isLoading) _keepRowsOnError = false;
      _checkFillsViewport();
    });

    // With no row left and more pages to come there is nothing to keep, only
    // the row that says the next page is loading.
    final loaded = searchState.value;
    final keepsRows =
        loaded != null &&
        (!loaded.hasMore ||
            withoutBlockedAuthors(
              loaded.lists,
              blocks,
              (list) => list.author,
            ).isNotEmpty);
    final shown = _keepRowsOnError && searchState.hasError && keepsRows
        ? AsyncData(loaded)
        : searchState;

    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8.0),
              child: TextField(
                controller: _searchController,
                onChanged: _onQueryChanged,
                cursorColor: Theme.of(context).colorScheme.onSurface,
                decoration: InputDecoration(
                  hintText: l10n.search_lists,
                  hintStyle: TextStyle(color: Colors.grey),
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _searchController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _searchController.clear();
                            _onQueryChanged('');
                          },
                        )
                      : null,
                  enabledBorder: OutlineInputBorder(
                    borderSide: BorderSide(
                      color: Theme.of(context).colorScheme.outline,
                    ),
                    borderRadius: BorderRadius.circular(56),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(56),
                    borderSide: BorderSide(
                      color: Theme.of(context).colorScheme.onSurface,
                      width: 1,
                    ),
                  ),
                  isDense: true,
                ),
              ),
            ),
            const ListQuickFilterBar(filterId: 'lists'),
            Expanded(
              child: RefreshIndicator(
                color: Theme.of(context).colorScheme.onSurface,
                onRefresh: () async {
                  _keepRowsOnError = false;
                  ref.invalidate(listSearchProvider);
                },
                child: !isOnline
                    ? WandererOfflineState(
                        title: l10n.offline_title,
                        body: l10n.offline_list_body,
                        retryLabel: l10n.offline_try_again,
                        onRetry: _retryOnline,
                      )
                    : AsyncLoader<ListSearchState>(
                        asyncValue: shown,
                        mockData: ListSearchState.mock(),
                        builder: (state) {
                          final lists = withoutBlockedAuthors(
                            state.lists,
                            blocks,
                            (list) => list.author,
                          );
                          if (lists.isEmpty && !state.hasMore) {
                            return Center(child: Text(l10n.no_lists_found));
                          }
                          if (lists.isEmpty) _checkFillsViewport();
                          return ListView.builder(
                            controller: _scrollController,
                            // The shell's bottom app bar (system inset
                            // included) plus the docked FAB's overhang.
                            padding: EdgeInsets.fromLTRB(
                              0,
                              0,
                              0,
                              MediaQuery.paddingOf(context).bottom + 24,
                            ),
                            itemCount: lists.length + (state.hasMore ? 1 : 0),
                            itemBuilder: (context, i) {
                              if (i == lists.length) {
                                return const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 16),
                                  child: Center(
                                    child: CircularProgressIndicator(),
                                  ),
                                );
                              }
                              return ListCard(
                                key: ValueKey(lists[i].id),
                                list: lists[i],
                                mini: false,
                                onListSelect: () =>
                                    context.push('/list/${lists[i].id}'),
                              );
                            },
                          );
                        },
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
