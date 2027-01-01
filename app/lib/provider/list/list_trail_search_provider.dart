import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/models/global_search_models.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/paged_load_more.dart';
import 'package:wanderer/provider/trail/trail_filter_provider.dart';
import 'package:wanderer/provider/trail/trail_library_provider.dart';

part 'list_trail_search_provider.g.dart';

/// Filter id of the trails offered for a list, for its quick filter bar.
const kListTrailFilterId = 'list_trails';

class ListTrailSearchState implements PagedState {
  final List<TrailSearchResult> trails;
  @override
  final int page;
  @override
  final int totalPages;

  const ListTrailSearchState({
    required this.trails,
    required this.page,
    required this.totalPages,
  });

  @override
  bool get hasMore => page < totalPages;
}

/// Trails to add to a list, narrowed by the filter [kListTrailFilterId]: the
/// user's own for an empty query, otherwise matches among their own and all
/// public trails.
@riverpod
class ListTrailSearch extends _$ListTrailSearch
    with PagedLoadMore<ListTrailSearchState> {
  TrailFilter? _filter;

  @override
  Future<ListTrailSearchState> build(String query) {
    resetPaging();
    // Only the value, as in `ProfileTrailsNotifier`: a retry of the filter
    // request must not reload the list. Null until it has loaded.
    _filter = ref.watch(
      trailFilterProvider(kListTrailFilterId).select((filter) => filter.value),
    );
    return _fetchPage(1);
  }

  @override
  Future<ListTrailSearchState> appendPage(
    ListTrailSearchState current,
    int nextPage,
  ) async {
    final next = await _fetchPage(nextPage);
    return ListTrailSearchState(
      trails: [...current.trails, ...next.trails],
      page: next.page,
      totalPages: next.totalPages,
    );
  }

  Future<ListTrailSearchState> _fetchPage(int page) async {
    final filter = _filter;
    final api = ref.read(apiProvider);
    final actorId = (await ref.read(authProvider.future))?.actorId;
    if (actorId == null) {
      return const ListTrailSearchState(trails: [], page: 1, totalPages: 1);
    }

    final own = 'author = $actorId';
    final sort = filter?.sort ?? TrailFilterSort.created;
    final order = filter?.sortOrder ?? SortOrder.desc;
    final defaultSort =
        sort == TrailFilterSort.created && order == SortOrder.desc;
    final response = await api.post(
      '/search/trails',
      data: {
        'q': query,
        'options': {
          'filter': [
            query.isEmpty ? own : '$own OR public = true',
            if (filter != null)
              filter.toFilterText(
                offlineTrailIds: filter.offlineOnly
                    ? ref.read(downloadedTrailIdsProvider)
                    : const {},
              ),
          ],
          // A search shows the best matches first unless a sort was chosen.
          if (query.isEmpty || !defaultSort)
            'sort': ['${sort.name}:${order.name}'],
          'hitsPerPage': 30,
          'page': page,
        },
      },
    );
    final List<dynamic> hits = response.data['hits'] ?? const [];
    return ListTrailSearchState(
      trails: [for (final hit in hits) TrailSearchResult.fromJson(hit)],
      page: page,
      totalPages: response.data['totalPages'] ?? 1,
    );
  }
}
