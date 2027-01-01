import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:wanderer/services/contour_worker.dart';
import 'package:wanderer/util/map/contour_tile.dart';

/// What became of the request for a zoom 12 elevation tile.
sealed class ElevationTile {
  const ElevationTile();
}

class ElevationFound extends ElevationTile {
  const ElevationFound(
    this.bytes, {
    required this.cacheControl,
    required this.contentType,
  });

  /// The image as its source sent it.
  final Uint8List bytes;
  final String cacheControl;
  final String contentType;
}

/// There is nothing at this place and there never will be, like open sea.
class ElevationAbsent extends ElevationTile {
  const ElevationAbsent();
}

/// Not to be had right now; a later request may succeed.
class ElevationUnavailable extends ElevationTile {
  const ElevationUnavailable();
}

/// Decoded elevation: the pixels, nothing for good ([absent]), or neither.
typedef _Decoded = ({Uint8List? pixels, bool absent});

const _Decoded _unavailable = (pixels: null, absent: false);
const _Decoded _absent = (pixels: null, absent: true);

/// Makes contour tiles from elevation tiles: decodes them, puts a tile and the
/// edges of its neighbours together, and has [ContourWorker] trace the result.
class ContourTiles {
  ContourTiles({
    required Future<ElevationTile> Function(int x, int y) elevation,
    ContourWorker? worker,
    this.neighbourTimeout = const Duration(seconds: 4),
    void Function(int x, int y)? onUndecodable,
  }) : _elevation = elevation,
       _worker = worker ?? ContourWorker(),
       _onUndecodable = onUndecodable;

  /// Decoded tiles are 1 MB each.
  static const _capacity = 24;

  final Future<ElevationTile> Function(int x, int y) _elevation;
  final ContourWorker _worker;
  final void Function(int x, int y)? _onUndecodable;

  /// How long a tile waits for its neighbours before it does without them.
  final Duration neighbourTimeout;

  /// Least recently used first. Futures, so that parallel requests for
  /// neighbouring tiles decode each elevation tile once.
  final Map<(int, int), Future<_Decoded>> _cache = {};

  /// The contour tile [z]/[x]/[y], or `null` when it cannot be made right now.
  /// It is not `complete` when a neighbouring elevation tile was missing that
  /// may be there later.
  Future<({Uint8List bytes, bool complete})?> tile(
    int z,
    int x,
    int y, {
    required bool imperial,
  }) async {
    final shift = z - elevationZoom;
    final column = x >> shift, row = y >> shift;
    final centre = await _load(column, row);
    if (centre.absent) return (bytes: Uint8List(0), complete: true);
    final pixels = centre.pixels;
    if (pixels == null) return null;

    final cells = contourCells(z);
    final side = cells + 2 * contourMargin;
    // The window's corner, in pixels of the middle elevation tile.
    final left = (x - (column << shift)) * cells - contourMargin;
    final top = (y - (row << shift)) * cells - contourMargin;

    const count = 1 << elevationZoom;
    final tiles = {(0, 0): pixels};
    var complete = true;
    Future<void> neighbour(int dx, int dy) async {
      final found = await _load(
        (column + dx) % count,
        row + dy,
      ).timeout(neighbourTimeout, onTimeout: () => _unavailable);
      if (found.pixels case final pixels?) {
        tiles[(dx, dy)] = pixels;
      } else if (!found.absent) {
        complete = false;
      }
    }

    // Only those the window reaches into, and none beyond the poles.
    await Future.wait([
      for (final dy in [
        0,
        if (top < 0 && row > 0) -1,
        if (top + side > elevationTileSize && row < count - 1) 1,
      ])
        for (final dx in [
          0,
          if (left < 0) -1,
          if (left + side > elevationTileSize) 1,
        ])
          if (dx != 0 || dy != 0) neighbour(dx, dy),
    ]);

    final bytes = await _worker.trace(
      _window(tiles, left, top, side),
      zoom: z,
      imperial: imperial,
    );
    return bytes == null ? null : (bytes: bytes, complete: complete);
  }

  Future<_Decoded> _load(int x, int y) {
    final key = (x, y);
    final cached = _cache.remove(key);
    if (cached != null) return _cache[key] = cached;

    final decoded = _decode(x, y);
    _cache[key] = decoded;
    while (_cache.length > _capacity) {
      _cache.remove(_cache.keys.first);
    }
    // Keep pixels only; everything else is asked for again.
    decoded.then((tile) {
      if (tile.pixels == null && identical(_cache[key], decoded)) {
        _cache.remove(key);
      }
    });
    return decoded;
  }

  /// Never throws.
  Future<_Decoded> _decode(int x, int y) async {
    try {
      switch (await _elevation(x, y)) {
        case ElevationAbsent():
          return _absent;
        case ElevationUnavailable():
          return _unavailable;
        case ElevationFound(:final bytes):
          try {
            return (pixels: await _rgba(bytes), absent: false);
          } catch (e) {
            _onUndecodable?.call(x, y);
            rethrow;
          }
      }
    } catch (e) {
      debugPrint('ContourTiles: no elevation (${e.runtimeType})');
      return _unavailable;
    }
  }

  static Future<Uint8List> _rgba(Uint8List encoded) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(encoded);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      // Checked before decoding: a small file can unpack to a huge image.
      if (descriptor.width != elevationTileSize ||
          descriptor.height != elevationTileSize) {
        throw const FormatException('not an elevation tile');
      }
      codec = await descriptor.instantiateCodec();
      image = (await codec.getNextFrame()).image;
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  /// Copies the window out of the middle tile and its neighbours in [tiles].
  /// Where there is no neighbour, the middle tile's edge is repeated.
  static Uint8List _window(
    Map<(int, int), Uint8List> tiles,
    int left,
    int top,
    int side,
  ) {
    const size = elevationTileSize;
    final middle = tiles[(0, 0)]!;
    final window = Uint8List(side * side * 4);
    for (var j = 0; j < side; j++) {
      final y = top + j;
      final dy = y < 0 ? -1 : (y < size ? 0 : 1);
      var i = 0;
      while (i < side) {
        final x = left + i;
        final dx = x < 0 ? -1 : (x < size ? 0 : 1);
        // Where the next tile starts, or the row ends.
        final end = math.min(side, (dx + 1) * size - left);
        final source = tiles[(dx, dy)];
        if (source != null) {
          window.setRange(
            (j * side + i) * 4,
            (j * side + end) * 4,
            source,
            ((y - dy * size) * size + x - dx * size) * 4,
          );
        } else {
          for (var k = i; k < end; k++) {
            window.setRange(
              (j * side + k) * 4,
              (j * side + k + 1) * 4,
              middle,
              (y.clamp(0, size - 1) * size + (left + k).clamp(0, size - 1)) * 4,
            );
          }
        }
        i = end;
      }
    }
    return window;
  }

  void close() {
    _worker.close();
    _cache.clear();
  }
}
