/// Makes a vector tile of contour lines from elevation pixels.
///
/// Pure Dart: it runs in a background isolate, and tests call it directly.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// Part of the tile URL. Raise it when the output changes, or the map goes on
/// showing the tiles it has cached.
const contourVersion = 5;

const contourMinZoom = 12, contourMaxZoom = 14;

/// Every contour zoom is traced from the elevation tiles of this one zoom, so a
/// line keeps its place when the map changes tiles.
const elevationZoom = 12, elevationTileSize = 512;

/// Elevation pixels the window has beyond the tile on every side. Enough to see
/// the whole of a small ring that reaches into the tile, so that all tiles and
/// zooms showing that spot agree on leaving it out.
const contourMargin = 5;

/// Elevation pixels along one side of a contour tile at [zoom].
int contourCells(int zoom) => elevationTileSize >> (zoom - elevationZoom);

/// The weight of a line by its height divided by the smallest interval (20 m or
/// 80 ft). The style draws and fades the lines by this: ranks 0 (200 m) and 2
/// (100 m) are the main lines, between them lie 1 (40 m) and 3 (20 m).
int contourRank(int step) {
  if (step % 10 == 0) return 0;
  if (step % 2 == 0) return 1;
  if (step % 5 == 0) return 2;
  return 3;
}

const _extent = 4096;

/// As `formatElevation` converts.
const _feetPerMetre = 3.28084;

/// Heights outside this range are not ground but missing data.
const _lowest = -500.0, _highest = 9000.0;

/// Closed rings narrower and lower than this many elevation pixels are noise.
const _minRing = 3;

/// How far a simplified line may leave the traced one, in tile units.
const _tolerance = 3.0;

/// The contour tile for [window]: RGBA terrarium pixels, the tile's own plus
/// [contourMargin] on every side. A tile without lines is empty.
Uint8List contourTile(
  Uint8List window, {
  required int zoom,
  required bool imperial,
}) {
  if (zoom < contourMinZoom || zoom > contourMaxZoom) {
    throw ArgumentError.value(zoom, 'zoom');
  }
  final cells = contourCells(zoom);
  final side = cells + 2 * contourMargin;
  if (window.length != side * side * 4) {
    throw ArgumentError.value(
      window.length,
      'window',
      'expected ${side * side * 4} bytes',
    );
  }

  // The smallest interval, and how many of them lie between lines at [zoom].
  final base = imperial ? 80 : 20;
  final stride = switch (zoom) {
    12 => 10,
    13 => 2,
    _ => 1,
  };

  final grid = _smooth(_heights(window, imperial: imperial), side);
  final levels = _trace(
    grid,
    side - 2,
    interval: stride * base,
    // Units per elevation pixel.
    scale: _extent / cells,
    // Grid sample 0 is window pixel 1, and a sample sits mid pixel.
    origin: 1.5 - contourMargin,
  );
  return _encode(levels, base);
}

/// Metres or feet per pixel, [double.nan] where there is no data.
Float32List _heights(Uint8List pixels, {required bool imperial}) {
  final heights = Float32List(pixels.length ~/ 4);
  for (var i = 0; i < heights.length; i++) {
    final metres =
        pixels[4 * i] * 256.0 +
        pixels[4 * i + 1] +
        pixels[4 * i + 2] / 256.0 -
        32768;
    heights[i] = metres < _lowest || metres > _highest
        ? double.nan
        : imperial
        ? metres * _feetPerMetre
        : metres;
  }
  return heights;
}

/// A light 3x3 blur, which calms the lines. It drops the outermost pixels, and
/// spreads "no data" to its neighbours instead of blurring it into a cliff.
Float32List _smooth(Float32List source, int side) {
  final width = side - 2;
  final out = Float32List(width * width);
  var i = 0;
  for (var y = 1; y <= width; y++) {
    for (var x = 1; x <= width; x++) {
      final c = y * side + x;
      out[i++] =
          (4 * source[c] +
              2 *
                  (source[c - 1] +
                      source[c + 1] +
                      source[c - side] +
                      source[c + side]) +
              source[c - side - 1] +
              source[c - side + 1] +
              source[c + side - 1] +
              source[c + side + 1]) /
          16;
    }
  }
  return out;
}

/// Marching squares over the [width] x [width] samples of [grid]: the lines of
/// every level, as x and y in tile units.
Map<int, List<Float64List>> _trace(
  Float32List grid,
  int width, {
  required int interval,
  required double scale,
  required double origin,
}) {
  // A crossing lies on the edge between two samples: 2 * sample for the edge to
  // its right, 2 * sample + 1 for the edge below it. A segment runs from one
  // edge to another, with the higher ground always on the same side.
  final segments = <int, List<int>>{};
  for (var y = 0; y < width - 1; y++) {
    for (var x = 0; x < width - 1; x++) {
      final i = y * width + x;
      final a = grid[i], b = grid[i + 1];
      final c = grid[i + width + 1], d = grid[i + width];
      if ((a + b + c + d).isNaN) continue;

      final low = math.min(math.min(a, b), math.min(c, d));
      final high = math.max(math.max(a, b), math.max(c, d));
      final last = (high / interval).floor();
      for (var k = (low / interval).floor() + 1; k <= last; k++) {
        if (k == 0) continue; // The sea's edge is the map's business.
        final level = k * interval;
        final top = 2 * i, bottom = 2 * (i + width);
        final left = 2 * i + 1, right = 2 * (i + 1) + 1;
        final code =
            (a >= level ? 8 : 0) |
            (b >= level ? 4 : 0) |
            (c >= level ? 2 : 0) |
            (d >= level ? 1 : 0);
        final edges = segments[k] ??= [];
        void add(int from, int to) => edges
          ..add(from)
          ..add(to);
        switch (code) {
          case 1:
            add(left, bottom);
          case 2:
            add(bottom, right);
          case 3:
            add(left, right);
          case 4:
            add(right, top);
          case 5:
            add(left, top);
            add(right, bottom);
          case 6:
            add(bottom, top);
          case 7:
            add(left, top);
          case 8:
            add(top, left);
          case 9:
            add(top, bottom);
          case 10:
            add(top, right);
            add(bottom, left);
          case 11:
            add(top, right);
          case 12:
            add(right, left);
          case 13:
            add(right, bottom);
          case 14:
            add(bottom, left);
        }
      }
    }
  }

  final next = Int32List(2 * width * width)
    ..fillRange(0, 2 * width * width, -1);
  final hasPrevious = Uint8List(2 * width * width);
  final levels = <int, List<Float64List>>{};

  for (final MapEntry(key: k, value: edges) in segments.entries) {
    final level = k * interval;
    for (var i = 0; i < edges.length; i += 2) {
      next[edges[i]] = edges[i + 1];
      hasPrevious[edges[i + 1]] = 1;
    }

    final points = <double>[];
    void addCrossing(int edge) {
      final i = edge >> 1;
      var x = (i % width).toDouble(), y = (i ~/ width).toDouble();
      final other = edge.isEven ? i + 1 : i + width;
      final t = (level - grid[i]) / (grid[other] - grid[i]);
      edge.isEven ? x += t : y += t;
      points
        ..add((x + origin) * scale)
        ..add((y + origin) * scale);
    }

    void follow(int start) {
      points.clear();
      var edge = start;
      addCrossing(edge);
      while (next[edge] >= 0) {
        final to = next[edge];
        next[edge] = -1;
        hasPrevious[to] = 0;
        addCrossing(to);
        edge = to;
      }
      final line = Float64List.fromList(points);
      if (!_isVisible(line) || _isSmallRing(line, _minRing * scale)) return;
      (levels[level] ??= []).add(_simplify(line));
    }

    // Lines with a start first; what is left after them are rings.
    for (var i = 0; i < edges.length; i += 2) {
      if (hasPrevious[edges[i]] == 0 && next[edges[i]] >= 0) follow(edges[i]);
    }
    for (var i = 0; i < edges.length; i += 2) {
      if (next[edges[i]] >= 0) follow(edges[i]);
    }
  }
  return levels;
}

({double width, double height, bool visible}) _bounds(Float64List line) {
  var left = line[0], right = line[0], top = line[1], bottom = line[1];
  for (var i = 2; i < line.length; i += 2) {
    left = math.min(left, line[i]);
    right = math.max(right, line[i]);
    top = math.min(top, line[i + 1]);
    bottom = math.max(bottom, line[i + 1]);
  }
  return (
    width: right - left,
    height: bottom - top,
    visible: right >= 0 && left <= _extent && bottom >= 0 && top <= _extent,
  );
}

/// Whether [line] reaches into the tile, not only its margin.
bool _isVisible(Float64List line) => _bounds(line).visible;

/// Judged by its size on the ground, never by its size in the tile: a ring left
/// out at one zoom must not appear, fully drawn, at the next.
bool _isSmallRing(Float64List line, double limit) {
  final n = line.length;
  if (line[0] != line[n - 2] || line[1] != line[n - 1]) return false;
  final bounds = _bounds(line);
  return bounds.width < limit && bounds.height < limit;
}

/// Douglas-Peucker. The ends of every piece that crosses a tile edge stay, so
/// that the neighbouring tile, which has the same piece, meets it exactly.
Float64List _simplify(Float64List line) {
  final count = line.length ~/ 2;
  if (count < 3) return line;

  final keep = Uint8List(count);
  keep[0] = keep[count - 1] = 1;
  for (var i = 1; i < count; i++) {
    for (var axis = 0; axis < 2; axis++) {
      final a = line[2 * i - 2 + axis], b = line[2 * i + axis];
      if ((a < 0) != (b < 0) || (a > _extent) != (b > _extent)) {
        keep[i - 1] = keep[i] = 1;
      }
    }
  }

  final spans = <(int, int)>[];
  for (var i = 1, from = 0; i < count; i++) {
    if (keep[i] == 1) {
      spans.add((from, i));
      from = i;
    }
  }
  while (spans.isNotEmpty) {
    final (from, to) = spans.removeLast();
    final ax = line[2 * from], ay = line[2 * from + 1];
    final dx = line[2 * to] - ax, dy = line[2 * to + 1] - ay;
    final length = dx * dx + dy * dy;
    var furthest = _tolerance * _tolerance;
    var split = -1;
    for (var i = from + 1; i < to; i++) {
      var ex = line[2 * i] - ax, ey = line[2 * i + 1] - ay;
      if (length > 0) {
        final t = ((ex * dx + ey * dy) / length).clamp(0.0, 1.0);
        ex -= t * dx;
        ey -= t * dy;
      }
      final distance = ex * ex + ey * ey;
      if (distance > furthest) {
        furthest = distance;
        split = i;
      }
    }
    if (split < 0) continue;
    keep[split] = 1;
    spans
      ..add((from, split))
      ..add((split, to));
  }

  return Float64List.fromList([
    for (var i = 0; i < count; i++)
      if (keep[i] == 1) ...[line[2 * i], line[2 * i + 1]],
  ]);
}

/// One layer `contour` with a line feature per height, carrying `ele` and
/// `rank`.
Uint8List _encode(Map<int, List<Float64List>> levels, int base) {
  final features = <Uint8List>[];
  final values = <Uint8List>[];
  final rankValues = <int, int>{};

  for (final MapEntry(key: level, value: lines) in levels.entries) {
    final geometry = _geometry(lines);
    if (geometry.isEmpty) continue;

    final rank = contourRank(level ~/ base);
    final rankValue = rankValues[rank] ??= () {
      values.add((_Message()..integer(5, rank)).take());
      return values.length - 1;
    }();
    values.add((_Message()..integer(6, _zigzag(level))).take());

    final feature = _Message()
      ..packed(2, [0, values.length - 1, 1, rankValue])
      ..integer(3, 2) // line string
      ..packed(4, geometry);
    features.add(feature.take());
  }
  if (features.isEmpty) return Uint8List(0);

  final layer = _Message()..bytes(1, utf8.encode('contour'));
  for (final feature in features) {
    layer.bytes(2, feature);
  }
  layer
    ..bytes(3, utf8.encode('ele'))
    ..bytes(3, utf8.encode('rank'));
  for (final value in values) {
    layer.bytes(4, value);
  }
  layer
    ..integer(5, _extent)
    ..integer(15, 2); // version
  return (_Message()..bytes(3, layer.take())).take();
}

/// The drawing commands for [lines]: move to the start, then line to the rest,
/// every point relative to the one before.
List<int> _geometry(List<Float64List> lines) {
  final commands = <int>[];
  var cursorX = 0, cursorY = 0;
  for (final line in lines) {
    // Rounded alike on both sides of a tile edge, also below zero.
    int at(int i) => (line[i] + 0.5).floor();
    final startX = at(0), startY = at(1);
    var x = startX, y = startY;
    final steps = <int>[];
    for (var i = 2; i < line.length; i += 2) {
      final toX = at(i), toY = at(i + 1);
      if (toX == x && toY == y) continue;
      steps
        ..add(_zigzag(toX - x))
        ..add(_zigzag(toY - y));
      x = toX;
      y = toY;
    }
    if (steps.isEmpty) continue;
    commands
      ..add(1 << 3 | 1) // move to, once
      ..add(_zigzag(startX - cursorX))
      ..add(_zigzag(startY - cursorY))
      ..add((steps.length ~/ 2) << 3 | 2) // line to
      ..addAll(steps);
    cursorX = x;
    cursorY = y;
  }
  return commands;
}

int _zigzag(int value) => (value << 1) ^ (value >> 63);

/// The little of protocol buffers a vector tile needs.
class _Message {
  final _out = BytesBuilder();

  void _varint(int value) {
    while (value > 0x7f) {
      _out.addByte(value & 0x7f | 0x80);
      value >>= 7;
    }
    _out.addByte(value);
  }

  void integer(int field, int value) {
    _varint(field << 3);
    _varint(value);
  }

  void bytes(int field, List<int> data) {
    _varint(field << 3 | 2);
    _varint(data.length);
    _out.add(data);
  }

  void packed(int field, List<int> values) {
    final inner = _Message();
    values.forEach(inner._varint);
    bytes(field, inner.take());
  }

  Uint8List take() => _out.takeBytes();
}
