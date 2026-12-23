import 'dart:async';

import 'package:maplibre/maplibre.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/models/global_search_models.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/moderation/block_set_change.dart';
import 'package:wanderer/provider/moderation/blocked_users_provider.dart';
import 'package:wanderer/provider/moderation/content_refresh_provider.dart';
import 'package:wanderer/provider/trail/trail_deletion_provider.dart';
import 'package:wanderer/provider/trail/trail_filter_provider.dart';
import 'package:wanderer/provider/trail/trail_library_provider.dart';

part 'map_trail_search_provider.g.dart';

@Riverpod(keepAlive: true)
class MapTrailSearch extends _$MapTrailSearch {
  LngLatBounds? _lastBounds;
  Timer? _debounce;

  /// Raised by every search and by every build, so an answer that belongs to
  /// an earlier search, or to a build before the last one, is dropped.
  int _request = 0;

  @override
  FutureOr<List<TrailSearchResult>> build({
    String? authorId,
    required String filterId,
  }) async {
    _request++;
    ref.onDispose(() => _debounce?.cancel());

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

    // A block takes effect at once: the blocked author's hits leave the list
    // here, and the last bounds are searched again so that an unblock brings
    // them back without the user moving the map.
    ref.listen(blockedUsersProvider, (previous, next) {
      final change = blockSetChange(previous, next);
      if (change == null) return;

      if (change.added.isNotEmpty) _removeAuthors(change.added);

      if (_lastBounds != null) {
        _debounce?.cancel();
        unawaited(_executeSearch(_lastBounds!));
      }
    });

    // Invalidating this provider would empty the list until the map moves, so
    // the refresh searches the last bounds again instead.
    ref.listen(contentRefreshProvider, (previous, next) {
      if (_lastBounds == null) return;
      _debounce?.cancel();
      unawaited(_executeSearch(_lastBounds!));
    });

    return [];
  }

  void _removeAuthors(Set<String> authors) {
    final current = state.value;
    if (current == null) return;
    final remaining = current
        .where((t) => !authors.contains(t.author))
        .toList();
    if (remaining.length == current.length) return;
    state = AsyncData(remaining);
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

  void searchInBounds(LngLatBounds bounds, {TrailFilter? passedFilter}) {
    _lastBounds = bounds;
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 400),
      () => _executeSearch(bounds, passedFilter: passedFilter),
    );
  }

  Future<void> _executeSearch(
    LngLatBounds bounds, {
    TrailFilter? passedFilter,
  }) async {
    final request = ++_request;
    final TrailFilter filter =
        passedFilter ?? await ref.read(trailFilterProvider(filterId).future);
    final user = await ref.read(authProvider.future);
    // The debounce timer is cancelled on dispose, but a search already past
    // it can still be awaiting the filter or the user when that happens.
    if (!ref.mounted || request != _request) return;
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
      final blocks = ref.read(blockedUsersProvider);
      return hits
          .map((json) => TrailSearchResult.fromJson(json))
          .where((trail) => !blocks.contains(trail.author))
          .toList();
    });
    if (!ref.mounted || request != _request) return;
    state = result;
  }
}
