import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/util/map/contour_tile.dart';

import '../../support/elevation_fixture.dart';
import '../../support/vector_tile.dart';

/// Heights are given at pixel centres, so these take a position in pixels.
HeightAt _surface(double Function(double x, double y) f) =>
    (gx, gy) => f(gx + 0.5, gy + 0.5);

final _bumpy = _surface(
  (x, y) => 1500 + 120 * sin(x / 23) * cos(y / 31) + 40 * sin((x + 2 * y) / 9),
);

List<ContourLine> _trace(
  HeightAt height,
  int z,
  int x,
  int y, {
  bool imperial = false,
}) => contourLines(
  contourTile(contourWindow(height, z, x, y), zoom: z, imperial: imperial),
);

/// Tile units per elevation pixel.
double _scale(int z) => 4096 / (512 >> (z - 12));

bool _closed(List<Point<int>> points) => points.first == points.last;

bool _inside(Point<int> p) => p.x > 0 && p.x < 4096 && p.y > 0 && p.y < 4096;

/// Where [lines] cross the edge at [at] (of x, or of y with [horizontal]),
/// as height and position along the edge.
List<(int, double)> _crossings(
  List<ContourLine> lines,
  int at, {
  required bool horizontal,
}) {
  final found = <(int, double)>[];
  for (final line in lines) {
    for (var i = 1; i < line.points.length; i++) {
      final p = line.points[i - 1], q = line.points[i];
      final a = horizontal ? p.y : p.x, b = horizontal ? q.y : q.x;
      if ((a < at) == (b < at)) continue;
      final from = horizontal ? p.x : p.y, to = horizontal ? q.x : q.y;
      final along = from + (to - from) * (at - a) / (b - a);
      if (along >= 0 && along <= 4096) found.add((line.ele, along));
    }
  }
  return found..sort((a, b) {
    final byHeight = a.$1.compareTo(b.$1);
    return byHeight != 0 ? byHeight : a.$2.compareTo(b.$2);
  });
}

/// Whether the segments properly cross.
bool _intersect(Point<int> a, Point<int> b, Point<int> c, Point<int> d) {
  int side(Point<int> p, Point<int> q, Point<int> r) =>
      ((q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)).sign;
  return side(a, b, c) * side(a, b, d) < 0 && side(c, d, a) * side(c, d, b) < 0;
}

void main() {
  test('cone: one closed ring per level, at its radius', () {
    final cone = _surface(
      (x, y) => max(905, 997 - 2 * sqrt(pow(x - 64, 2) + pow(y - 64, 2))),
    );
    final lines = _trace(cone, 14, 0, 0);

    expect(lines.map((l) => l.ele).toList()..sort(), [
      for (var level = 910; level <= 990; level += 10) level,
    ]);
    for (final line in lines) {
      expect(_closed(line.points), isTrue, reason: '${line.ele}');
      for (final p in line.points) {
        final radius = sqrt(
          pow(p.x / _scale(14) - 64, 2) + pow(p.y / _scale(14) - 64, 2),
        );
        expect(radius, closeTo((997 - line.ele) / 2, 0.5));
      }
    }
  });

  for (final (z, interval) in [(12, 100), (13, 20), (14, 10)]) {
    test('tilted plane at zoom $z: straight lines every $interval m', () {
      double plane(double x, double y) => 1003 + 0.5 * x + 0.25 * y;
      final lines = _trace(_surface(plane), z, 0, 0);
      final cells = 512 >> (z - 12);

      final inside = [
        for (var level = 0; level < 3000; level += interval)
          if (level > plane(0, 0) && level < plane(cells + 0.0, cells + 0.0))
            level,
      ];
      expect(inside, isNotEmpty);
      expect(lines.map((l) => l.ele), containsAll(inside));
      expect(lines.map((l) => l.ele % interval), everyElement(0));
      expect(lines.map((l) => l.ele).toSet(), hasLength(lines.length));
      for (final line in lines) {
        for (final p in line.points) {
          final height = plane(p.x / _scale(z), p.y / _scale(z));
          // Distance to the true line, in pixels.
          final off = (height - line.ele).abs() / sqrt(0.5 * 0.5 + 0.25 * 0.25);
          expect(off, lessThan(0.5), reason: '${line.ele} at $p');
        }
      }
    });
  }

  test('saddle: lines neither cross nor end inside the tile', () {
    final lines = _trace(
      _surface((x, y) => 1000 + 0.1 * (x - 64) * (y - 64)),
      14,
      0,
      0,
    );
    expect(lines.where((l) => l.ele == 1000), hasLength(2));

    final segments = [
      for (final line in lines)
        for (var i = 1; i < line.points.length; i++)
          (line.points[i - 1], line.points[i]),
    ];
    for (var i = 0; i < segments.length; i++) {
      for (var j = i + 1; j < segments.length; j++) {
        final (a, b) = segments[i];
        final (c, d) = segments[j];
        expect(_intersect(a, b, c, d), isFalse, reason: '$a$b and $c$d');
      }
    }
    for (final line in lines.where((l) => !_closed(l.points))) {
      expect(_inside(line.points.first), isFalse, reason: '${line.ele}');
      expect(_inside(line.points.last), isFalse, reason: '${line.ele}');
    }
  });

  test('flat ground has no line, also exactly on a level', () {
    for (final height in [505.0, 500.0]) {
      expect(
        contourTile(
          contourWindow((_, _) => height, 14, 0, 0),
          zoom: 14,
          imperial: false,
        ),
        isEmpty,
      );
    }
  });

  test('samples exactly on levels give one line per level', () {
    final lines = _trace((gx, gy) => 1000 + 5.0 * gx, 14, 0, 0);
    final expected = [for (var level = 1000; level <= 1630; level += 10) level];

    expect(lines.map((l) => l.ele).toList()..sort(), expected);
    for (final line in lines) {
      for (var i = 1; i < line.points.length; i++) {
        expect(
          line.points[i],
          isNot(line.points[i - 1]),
          reason: '${line.ele}',
        );
      }
      expect(line.points.length, greaterThan(1));
    }
  });

  test('no line at 0 m, lines with negative heights below it', () {
    final lines = _trace(_surface((x, y) => x - 64), 14, 0, 0);
    final levels = lines.map((l) => l.ele).toSet();

    expect(levels, isNot(contains(0)));
    expect(levels, containsAll([-60, -10, 10, 60]));
    expect(lines.where((l) => l.ele < 0).map((l) => l.rank), isNotEmpty);
  });

  test('pixels without data give no lines, also next to the blur', () {
    for (final noData in [-32768.0, -501.0, 9001.0, 30000.0]) {
      expect(
        _trace((gx, gy) => gx < 64 ? noData : 505, 14, 0, 0),
        isEmpty,
        reason: '$noData',
      );
    }

    final half = _trace((gx, gy) => gx < 64 ? -32768 : 505.0 + gy, 14, 0, 0);
    expect(half, isNotEmpty);
    for (final line in half) {
      expect(line.ele, inInclusiveRange(505 - 8, 505 + 136));
      for (final p in line.points) {
        expect(p.x, greaterThan(64 * _scale(14)));
      }
    }
  });

  for (final z in [12, 13, 14]) {
    for (final horizontal in [false, true]) {
      // One edge inside a zoom 12 elevation tile and one between two of them.
      for (final step in [1, 0]) {
        final shift = z - 12;
        if (step == 1 && shift == 0) continue;
        final first = (100 << shift) + (step == 1 ? 0 : (1 << shift) - 1);
        final other = 100 << shift;
        final where = step == 1 ? 'inside' : 'between';
        final direction = horizontal ? 'above each other' : 'side by side';

        test(
          'zoom $z, tiles $direction, $where elevation tiles: lines meet',
          () {
            final (x, y) = horizontal ? (other, first) : (first, other);
            final before = _trace(_bumpy, z, x, y);
            final after = horizontal
                ? _trace(_bumpy, z, x, y + 1)
                : _trace(_bumpy, z, x + 1, y);

            final left = _crossings(before, 4096, horizontal: horizontal);
            final right = _crossings(after, 0, horizontal: horizontal);
            expect(left, isNotEmpty);
            expect(right.map((c) => c.$1), left.map((c) => c.$1));
            for (var i = 0; i < left.length; i++) {
              expect(right[i].$2, closeTo(left[i].$2, 4));
            }
          },
        );
      }
    }
  }

  test('a small ring is left out at every zoom, also on a tile edge', () {
    // Four raised pixels around the edge between two zoom 14 tiles.
    double knoll(int gx, int gy) =>
        (gx == 127 || gx == 128) && (gy == 63 || gy == 64) ? 505 : 495;

    expect(_trace(knoll, 12, 0, 0), isEmpty);
    expect(_trace(knoll, 13, 0, 0), isEmpty);
    expect(_trace(knoll, 14, 0, 0), isEmpty);
    expect(_trace(knoll, 14, 1, 0), isEmpty);
  });

  test('a ring of 3 pixels or more stays, at every zoom', () {
    double knoll(int gx, int gy) =>
        gx >= 40 && gx < 44 && gy >= 40 && gy < 44 ? 505 : 495;

    for (final z in [12, 13, 14]) {
      expect(_trace(knoll, z, 0, 0).map((l) => l.ele), [500], reason: '$z');
    }
  });

  test('missing neighbours, their edges repeated, leave lines to the edge', () {
    double slope(int gx, int gy) => 1003.0 + 2 * gy.clamp(0, 127);
    final lines = _trace(slope, 14, 0, 0);

    final points = lines.expand((l) => l.points);
    expect(points.map((p) => p.x).reduce(min), lessThanOrEqualTo(0));
    expect(points.map((p) => p.x).reduce(max), greaterThanOrEqualTo(4096));
  });

  for (final (z, interval) in [(12, 400), (13, 80), (14, 40)]) {
    test('feet at zoom $z: every $interval ft', () {
      final lines = _trace(_bumpy, z, 0, 0, imperial: true);

      expect(lines, isNotEmpty);
      expect(lines.map((l) => l.ele % interval), everyElement(0));
      // 1500 m is 4921 ft.
      expect(
        lines.map((l) => l.ele),
        everyElement(inInclusiveRange(4300, 5500)),
      );
    });
  }

  for (final (imperial, base) in [(false, 10), (true, 40)]) {
    test('each zoom keeps the lines before it (step $base)', () {
      Set<(int, int)> levels(int z) => {
        for (var x = 0; x < 1 << (z - 12); x++)
          for (var y = 0; y < 1 << (z - 12); y++)
            for (final line in _trace(
              _bumpy,
              z,
              (3 << (z - 12)) + x,
              (5 << (z - 12)) + y,
              imperial: imperial,
            ))
              (line.ele, line.rank),
      };
      final z12 = levels(12), z13 = levels(13), z14 = levels(14);

      expect(z13, containsAll(z12));
      expect(z14, containsAll(z13));
      expect(z13.length, greaterThan(z12.length));
      expect(z14.length, greaterThan(z13.length));
      for (final (ele, rank) in z14) {
        expect(rank, contourRank(ele ~/ base), reason: '$ele');
      }
    });
  }

  test('contourRank', () {
    final expected = {
      0: [0, 50, -50, 100],
      1: [10, -10, 20, 40, 60],
      2: [2, -4, 8, 52],
      3: [5, -5, 15, 45, 55],
      4: [1, -1, 3, 47, 51],
    };
    for (final MapEntry(key: rank, value: steps) in expected.entries) {
      for (final step in steps) {
        expect(contourRank(step), rank, reason: 'step $step');
      }
    }
  });

  test('encodes one layer of lines with whole ele and rank', () {
    final layers = decodeVectorTile(
      contourTile(contourWindow(_bumpy, 13, 0, 0), zoom: 13, imperial: false),
    );

    expect(layers, hasLength(1));
    expect(layers.single.name, 'contour');
    expect(layers.single.version, 2);
    expect(layers.single.extent, 4096);
    for (final feature in layers.single.features) {
      expect(feature.type, 2);
      expect(feature.attributes.keys, ['ele', 'rank']);
      expect(feature.attributes.values, everyElement(isA<int>()));
      expect(feature.lines, isNotEmpty);
    }
    // One feature per height.
    final heights = layers.single.features.map((f) => f.attributes['ele']);
    expect(heights.toSet(), hasLength(layers.single.features.length));
  });

  test('refuses a window of the wrong size', () {
    expect(
      () => contourTile(Uint8List(16), zoom: 14, imperial: false),
      throwsArgumentError,
    );
  });
}
