import 'dart:async';

import 'package:maplibre/maplibre.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/models/global_search_models.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/trail/trail_deletion_provider.dart';
import 'package:wanderer/provider/trail/trail_filter_provider.dart';
import 'package:wanderer/provider/trail/trail_library_provider.dart';

part 'map_trail_search_provider.g.dart';

@Riverpod(keepAlive: true)
class MapTrailSearch extends _$MapTrailSearch {
  LngLatBounds? _lastBounds;
  Timer? _debounce;

  /// Numbers the searches; only the latest one may write its answer.
  int _generation = 0;
  final _waiters = <Completer<void>>[];

  @override
  FutureOr<List<TrailSearchResult>> build({
    String? authorId,
    required String filterId,
  }) async {
    // The notifier survives a rebuild, so a search still in flight would
    // otherwise write its answer into the fresh state.
    ref.onDispose(() {
      _debounce?.cancel();
      _generation++;
      _finishWaiters();
    });

    ref.listen(trailFilterProvider(filterId), (previous, next) {
      if (_lastBounds != null && next.hasValue && !next.isLoading) {
        final currentFilter = next.value;
        if (currentFilter != null) {
          searchInBounds(_lastBounds!, passedFilter: currentFilter);
        }
      }
    });

    // A deleted trail must leave the bottom-sheet list immediately rather than
    // waiting for the next bounds search: the user is popped straight back
    // onto the map from the detail screen without moving the camera, so
    // nothing would re-run the search. Re-running it wouldn't be reliable
    // anyway — Meilisearch's index drops the document asynchronously, so a
    // search fired right after the DELETE can still return the hit.
    ref.listen(trailDeletionsProvider, (previous, next) {
      if (next != null) _removeTrail(next.id);
    });

    return [];
  }

  void _removeTrail(String id) {
    final current = state.value;
    if (current == null) return;
    final remaining = current.where((t) => t.id != id).toList();
    if (remaining.length == current.length) return;
    // Written as AsyncData, not `state = AsyncData(...)` on a loading state:
    // if a bounds search is in flight it will overwrite this shortly anyway,
    // and the deleted trail is gone from the server by then.
    state = AsyncData(remaining);
  }

  /// Searches [bounds] after a short pause. The returned future completes once
  /// the latest search has ended, however it ended: answered, failed, skipped
  /// because the connection is gone, replaced, or dropped because the provider
  /// was rebuilt. A search that a later call replaces never completes it with
  /// its own, older answer.
  Future<void> searchInBounds(
    LngLatBounds bounds, {
    TrailFilter? passedFilter,
  }) {
    _lastBounds = bounds;
    final generation = ++_generation;
    final done = Completer<void>();
    _waiters.add(done);
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 400),
      () => _executeSearch(generation, bounds, passedFilter),
    );
    return done.future;
  }

  void _finishWaiters() {
    final waiting = List.of(_waiters);
    _waiters.clear();
    for (final waiter in waiting) {
      waiter.complete();
    }
  }

  Future<void> _executeSearch(
    int generation,
    LngLatBounds bounds,
    TrailFilter? passedFilter,
  ) async {
    try {
      await _search(generation, bounds, passedFilter);
    } finally {
      if (generation == _generation) _finishWaiters();
    }
  }

  Future<void> _search(
    int generation,
    LngLatBounds bounds,
    TrailFilter? passedFilter,
  ) async {
    final TrailFilter filter;
    final UserEntity? user;
    try {
      filter =
          passedFilter ?? await ref.read(trailFilterProvider(filterId).future);
      user = await ref.read(authProvider.future);
    } catch (error, stackTrace) {
      if (_isCurrent(generation) && ref.read(onlineStatusProvider)) {
        state = AsyncError(error, stackTrace);
      }
      return;
    }
    // The debounce timer is cancelled on dispose, but a search already past
    // it can still be awaiting the filter or the user when that happens.
    if (!_isCurrent(generation)) return;
    if (!ref.read(onlineStatusProvider)) return;
    final api = ref.read(apiProvider);

    state = const AsyncLoading();
    final result = await AsyncValue.guard(() async {
      final filterText = filter.toFilterText(
        actor: user?.actorId ?? "",
        includeGeo: false,
        offlineTrailIds: offlineTrailIdsForMapSearch(
          ref,
          offlineOnly: filter.offlineOnly,
          authorId: authorId,
        ),
      );

      // Wrap coordinate longitudes to [-180, 180]
      double wrapLng(double lng) {
        return ((((lng + 180) % 360) + 360) % 360) - 180;
      }

      final neLat = bounds.latitudeNorth;
      final neLng = wrapLng(bounds.longitudeEast);
      final swLat = bounds.latitudeSouth;
      final swLng = wrapLng(bounds.longitudeWest);

      final response = await api.post(
        '/search/trails',
        data: {
          'q': '',
          'options': {
            'filter': [
              '_geoBoundingBox([$neLat, $neLng], [$swLat, $swLng])',
              if (filterText.isNotEmpty) filterText,
              if (authorId != null) 'author = $authorId',
            ],
            'sort': ["${filter.sort.name}:${filter.sortOrder.name}"],
            'attributesToRetrieve': [...defaultTrailSearchAttributes],
            'hitsPerPage': 100,
            'page': 1,
          },
        },
      );

      final List<dynamic> hits = response.data['hits'] ?? [];
      return hits.map((json) => TrailSearchResult.fromJson(json)).toList();
    });
    // A newer search owns the state now, and its own answer is on its way.
    if (!_isCurrent(generation)) return;
    // A search that failed because the connection dropped keeps the loading
    // state; the search after the reconnect replaces it.
    if (result.hasError && !ref.read(onlineStatusProvider)) return;
    state = result;
  }

  bool _isCurrent(int generation) => ref.mounted && generation == _generation;
}
