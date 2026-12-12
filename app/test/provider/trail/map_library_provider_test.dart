import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/trail/map_library_provider.dart';
import 'package:wanderer/provider/trail/map_viewport_provider.dart';
import 'package:wanderer/provider/trail/trail_filter_provider.dart';
import 'package:wanderer/provider/trail/trail_library_provider.dart';
import 'package:wanderer/util/trail/offline_filter_bounds.dart';

import '../../routes/map_test_support.dart';

class _StubFilter extends TrailFilterNotifier {
  @override
  Future<TrailFilter> build(String filterId) async =>
      buildDefaultTrailFilter(kOfflineTrailFilterValues);
}

class _PendingFilter extends TrailFilterNotifier {
  @override
  Future<TrailFilter> build(String filterId) => Completer<TrailFilter>().future;
}

const _area = ml.LngLatBounds(
  longitudeWest: 10,
  longitudeEast: 12,
  latitudeSouth: 46,
  latitudeNorth: 48,
);

final _trails = [
  libraryTrail('a', lat: 47.0, lon: 11.0),
  libraryTrail('b', lat: 46.5, lon: 10.5),
  libraryTrail('far', lat: -33.0, lon: 151.0),
];

ProviderContainer _container({
  List<Trail>? library,
  TrailFilterNotifier Function()? filter,
}) {
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      trailLibraryProvider.overrideWith(
        () => MapStubLibrary(library ?? _trails),
      ),
      trailFilterProvider('map').overrideWith(filter ?? _StubFilter.new),
    ],
  );
  addTearDown(container.dispose);
  container.listen(mapLibraryIndexProvider('map'), (_, _) {});
  container.listen(mapLibraryViewProvider('map'), (_, _) {});
  return container;
}

Future<void> _filterLoaded(ProviderContainer container) async {
  await container.read(trailFilterProvider('map').future);
}

void main() {
  test('a new viewport re-queries the index and does not rebuild it', () async {
    final container = _container();
    await _filterLoaded(container);
    container.read(mapViewportProvider.notifier).set(_area, 9);

    final index = container.read(mapLibraryIndexProvider('map'));
    final view = container.read(mapLibraryViewProvider('map'));
    expect(view!.inView.map((t) => t.id), ['a', 'b']);

    container
        .read(mapViewportProvider.notifier)
        .set(
          const ml.LngLatBounds(
            longitudeWest: 100,
            longitudeEast: 160,
            latitudeSouth: -40,
            latitudeNorth: -20,
          ),
          5,
        );

    expect(container.read(mapLibraryIndexProvider('map')), same(index));
    final moved = container.read(mapLibraryViewProvider('map'));
    expect(moved, isNot(same(view)));
    expect(moved!.inView.map((t) => t.id), ['far']);
  });

  test('a filter update builds a new index', () async {
    final container = _container();
    await _filterLoaded(container);
    final index = container.read(mapLibraryIndexProvider('map'));
    expect(index, isNotNull);

    container
        .read(trailFilterProvider('map').notifier)
        .updateFilter((f) => f.copyWith(sort: TrailFilterSort.name));

    final rebuilt = container.read(mapLibraryIndexProvider('map'));
    expect(rebuilt, isNotNull);
    expect(rebuilt, isNot(same(index)));
  });

  test('a change of the library builds a new index', () async {
    final container = _container();
    await _filterLoaded(container);
    container.read(mapViewportProvider.notifier).set(_area, 9);
    final index = container.read(mapLibraryIndexProvider('map'));

    (container.read(trailLibraryProvider.notifier) as MapStubLibrary).replace([
      libraryTrail('c', lat: 47.2, lon: 11.2),
    ]);

    expect(container.read(mapLibraryIndexProvider('map')), isNot(same(index)));
    expect(
      container.read(mapLibraryViewProvider('map'))!.inView.map((t) => t.id),
      ['c'],
    );
  });

  test('without a viewport there is no view', () async {
    final container = _container();
    await _filterLoaded(container);

    expect(container.read(mapLibraryIndexProvider('map')), isNotNull);
    expect(container.read(mapLibraryViewProvider('map')), isNull);
  });

  test('without a filter value there is no index and no view', () {
    final container = _container(filter: _PendingFilter.new);
    container.read(mapViewportProvider.notifier).set(_area, 9);

    expect(container.read(mapLibraryIndexProvider('map')), isNull);
    expect(container.read(mapLibraryViewProvider('map')), isNull);
  });

  test(
    'an empty library gives an empty collection and an empty list',
    () async {
      final container = _container(library: const []);
      await _filterLoaded(container);
      container.read(mapViewportProvider.notifier).set(_area, 9);

      final view = container.read(mapLibraryViewProvider('map'))!;

      expect(view.inView, isEmpty);
      expect(view.featureCollection, {
        'type': 'FeatureCollection',
        'features': <Object>[],
      });
    },
  );
}
