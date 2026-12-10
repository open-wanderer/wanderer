import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpx/gpx.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:wanderer/components/map/trail_outline.dart';
import 'package:wanderer/models/trail.dart';

/// A style that keeps its layers in draw order and rejects what the native one
/// rejects: a duplicate id, a missing `belowLayerId`, an unknown removal.
class _FakeStyle extends ml.StyleController {
  _FakeStyle({bool withBreadcrumb = true}) {
    if (withBreadcrumb) layers.add('breadcrumb-route');
  }

  final layers = <String>[];
  final sources = <String>{};

  /// GeoJSON of every source added, in order.
  final drawnData = <String>[];

  /// Layer ids whose [addLayer] throws once.
  final failing = <String>{};

  @override
  Future<void> addSource(ml.Source source) async {
    _calls++;
    await Future<void>.delayed(Duration.zero);
    if (!sources.add(source.id)) throw StateError('duplicate ${source.id}');
    drawnData.add((source as ml.GeoJsonSource).data);
  }

  @override
  Future<void> addImageFromIconData({
    required String id,
    required IconData iconData,
    int size = 200,
    Color color = const Color(0xFF000000),
  }) {
    _calls++;
    return Future<void>.delayed(Duration.zero);
  }

  @override
  Future<void> addLayer(
    ml.StyleLayer layer, {
    String? belowLayerId,
    String? aboveLayerId,
    int? atIndex,
  }) async {
    _calls++;
    await Future<void>.delayed(Duration.zero);
    if (failing.remove(layer.id)) throw StateError('native failure');
    if (layers.contains(layer.id)) throw StateError('duplicate ${layer.id}');
    if (belowLayerId == null) {
      layers.add(layer.id);
      return;
    }
    final at = layers.indexOf(belowLayerId);
    if (at < 0) throw StateError('no layer $belowLayerId');
    layers.insert(at, layer.id);
  }

  @override
  Future<void> removeLayer(String id) async {
    _calls++;
    await Future<void>.delayed(Duration.zero);
    if (!layers.remove(id)) throw StateError('unknown layer $id');
  }

  @override
  Future<void> removeSource(String id) async {
    _calls++;
    await Future<void>.delayed(Duration.zero);
    if (!sources.remove(id)) throw StateError('unknown source $id');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _drawn = ['trail-casing', 'trail-route', 'trail-arrows'];
const _belowRecorded = [..._drawn, 'breadcrumb-route'];

Trail _trail({double endLat = 47.001}) => Trail(
  id: 'trail',
  name: 'Trail',
  created: DateTime(2026),
  updated: DateTime(2026),
  expand: TrailExpand(
    gpx: Gpx()
      ..trks = [
        Trk(
          trksegs: [
            Trkseg(
              trkpts: [
                Wpt(lat: 47.0, lon: 9.0),
                Wpt(lat: endLat, lon: 9.0),
              ],
            ),
          ],
        ),
      ],
  ),
);

/// Style calls made so far across all fake styles; [_settle] waits until it
/// stops growing.
int _calls = 0;

/// Lets every queued step run to the end: the queue is idle once no style call
/// has been made for a few consecutive timer turns.
Future<void> _settle() async {
  var quiet = 0;
  while (quiet < 5) {
    final before = _calls;
    await Future<void>.delayed(const Duration(milliseconds: 2));
    quiet = _calls == before ? quiet + 1 : 0;
  }
}

void main() {
  late TrailOutline outline;
  late _FakeStyle style;

  setUp(() {
    outline = TrailOutline();
    style = _FakeStyle();
  });

  test(
    'attach with a trail adds casing, route and arrows below the anchor',
    () async {
      outline.setTrail(_trail());
      outline.attach(style, belowLayerId: 'breadcrumb-route');
      await _settle();
      expect(style.layers, _belowRecorded);
    },
  );

  test('hiding removes everything and showing restores the order', () async {
    outline.setTrail(_trail());
    outline.attach(style, belowLayerId: 'breadcrumb-route');
    await _settle();

    outline.setVisible(false);
    await _settle();
    expect(style.layers, ['breadcrumb-route']);
    expect(style.sources, isEmpty);

    outline.setVisible(true);
    await _settle();
    expect(style.layers, _belowRecorded);
  });

  test('a style loaded while hidden stays clean until shown', () async {
    outline.setTrail(_trail());
    outline.attach(style, belowLayerId: 'breadcrumb-route');
    await _settle();
    outline.setVisible(false);
    await _settle();

    final next = _FakeStyle();
    outline.detach();
    outline.attach(next, belowLayerId: 'breadcrumb-route');
    await _settle();
    expect(next.layers, ['breadcrumb-route']);

    outline.setVisible(true);
    await _settle();
    expect(next.layers, _belowRecorded);
  });

  test('a trail that arrives after attach is added below the anchor', () async {
    outline.attach(style, belowLayerId: 'breadcrumb-route');
    await _settle();
    expect(style.layers, ['breadcrumb-route']);

    outline.setTrail(_trail());
    await _settle();
    expect(style.layers, _belowRecorded);
  });

  test('a trail that arrives while hidden waits for the next show', () async {
    outline.setVisible(false);
    outline.attach(style, belowLayerId: 'breadcrumb-route');
    outline.setTrail(_trail());
    await _settle();
    expect(style.layers, ['breadcrumb-route']);

    outline.setVisible(true);
    await _settle();
    expect(style.layers, _belowRecorded);
  });

  test('taps without waiting end in the state of the last one', () async {
    outline.setTrail(_trail());
    outline.attach(style, belowLayerId: 'breadcrumb-route');
    await _settle();

    outline.setVisible(false);
    outline.setVisible(true);
    await _settle();
    expect(style.layers, _belowRecorded);

    outline.setVisible(true);
    outline.setVisible(false);
    await _settle();
    expect(style.layers, ['breadcrumb-route']);
  });

  test(
    'rapid toggling mid-add never throws and settles on the last tap',
    () async {
      outline.setTrail(_trail());
      outline.attach(style, belowLayerId: 'breadcrumb-route');
      for (var i = 0; i < 5; i++) {
        outline.setVisible(false);
        outline.setVisible(true);
      }
      outline.setVisible(false);
      await _settle();
      expect(style.layers, ['breadcrumb-route']);
      expect(style.sources, isEmpty);
    },
  );

  test(
    'a new style attached during an add on the old one gets the layers',
    () async {
      outline.setTrail(_trail());
      outline.attach(style, belowLayerId: 'breadcrumb-route');
      await Future<void>.delayed(Duration.zero);

      final next = _FakeStyle();
      outline.detach();
      outline.attach(next, belowLayerId: 'breadcrumb-route');
      await _settle();
      expect(next.layers, _belowRecorded);
    },
  );

  test('a failed add does not block later calls', () async {
    style.failing.add('trail-route');
    outline.setTrail(_trail());
    outline.attach(style, belowLayerId: 'breadcrumb-route');
    await _settle();

    outline.setVisible(false);
    await _settle();
    expect(style.layers, ['breadcrumb-route']);

    outline.setVisible(true);
    await _settle();
    expect(style.layers, _belowRecorded);
  });

  test('attaching without an anchor appends the layers', () async {
    final bare = _FakeStyle(withBreadcrumb: false);
    outline.setTrail(_trail());
    outline.attach(bare);
    await _settle();
    expect(bare.layers, _drawn);
  });

  test('an edited track replaces the drawn one in the same place', () async {
    outline.setTrail(_trail());
    outline.attach(style, belowLayerId: 'breadcrumb-route');
    await _settle();

    outline.setTrail(_trail(endLat: 47.5));
    await _settle();
    expect(style.layers, _belowRecorded);
    expect(style.drawnData, hasLength(2));
    expect(style.drawnData.last, contains('47.5'));
  });

  test('a trail with the same track is not redrawn', () async {
    final trail = _trail();
    outline.setTrail(trail);
    outline.attach(style);
    await _settle();

    outline.setTrail(trail.copyWith(name: 'Renamed'));
    await _settle();
    expect(style.drawnData, hasLength(1));
  });

  test('a track edited while hidden is drawn on the next show', () async {
    outline.setTrail(_trail());
    outline.attach(style);
    outline.setVisible(false);
    await _settle();

    outline.setTrail(_trail(endLat: 47.5));
    await _settle();
    expect(style.layers, ['breadcrumb-route']);

    outline.setVisible(true);
    await _settle();
    expect(style.drawnData.last, contains('47.5'));
  });

  test('edits during an add end with the last track', () async {
    outline.setTrail(_trail());
    outline.attach(style, belowLayerId: 'breadcrumb-route');
    await Future<void>.delayed(Duration.zero);
    outline.setTrail(_trail(endLat: 47.4));
    outline.setTrail(_trail(endLat: 47.5));
    await _settle();
    expect(style.layers, _belowRecorded);
    expect(style.drawnData.last, contains('47.5'));
  });

  test('a trail that loses its track is removed', () async {
    outline.setTrail(_trail());
    outline.attach(style);
    await _settle();

    outline.setTrail(_trail().copyWith(expand: null));
    await _settle();
    expect(style.layers, ['breadcrumb-route']);
  });

  test(
    'a new style attached during a replacement gets the new track',
    () async {
      outline.setTrail(_trail());
      outline.attach(style);
      await _settle();
      outline.setTrail(_trail(endLat: 47.5));
      await Future<void>.delayed(Duration.zero);

      final next = _FakeStyle();
      outline.attach(next, belowLayerId: 'breadcrumb-route');
      await _settle();
      expect(next.layers, _belowRecorded);
      expect(next.drawnData.single, contains('47.5'));
    },
  );
}
