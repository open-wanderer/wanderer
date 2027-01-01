import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:wanderer/services/contour_tiles.dart';

/// Loads zoom 12 elevation tiles from upstream for the tile proxy. Shading and
/// contours both need them, so each is requested once: calls at the same moment
/// share the request, later ones are answered from memory.
///
/// Nothing is logged that names a tile: it would say where the user is.
class ElevationLoader {
  ElevationLoader({
    this.maxBytes = 24 * 1024 * 1024,
    this.timeout = const Duration(seconds: 30),
  });

  /// A usual tile is well below 200 KB.
  static const _maxTileBytes = 4 * 1024 * 1024;

  /// What remembering that there is no tile counts as, so that those are
  /// limited as well.
  static const _absentBytes = 128;

  /// Of images kept in memory.
  final int maxBytes;

  /// For a whole answer.
  final Duration timeout;

  final HttpClient _client = HttpClient()
    ..maxConnectionsPerHost = 8
    ..connectionTimeout = const Duration(seconds: 8);

  final Map<(int, int), Future<ElevationTile>> _running = {};

  /// Least recently used first.
  final Map<(int, int), ElevationTile> _cache = {};
  int _bytes = 0;

  /// The elevation tile [x]/[y], which is found at [url]. Never throws.
  Future<ElevationTile> load(int x, int y, String url) {
    final key = (x, y);
    final running = _running[key];
    if (running != null) return running;

    final cached = _cache.remove(key);
    if (cached != null) return Future.value(_cache[key] = cached);

    return _running[key] = _fetch(url).then((tile) {
      _running.remove(key);
      if (tile is! ElevationUnavailable) _remember(key, tile);
      return tile;
    });
  }

  /// Drops a tile that turned out to be damaged, so that it is asked for again.
  void forget(int x, int y) {
    final tile = _cache.remove((x, y));
    if (tile != null) _bytes -= _sizeOf(tile);
  }

  void close() {
    _client.close(force: true);
    _cache.clear();
    _bytes = 0;
  }

  void _remember((int, int) key, ElevationTile tile) {
    _cache[key] = tile;
    _bytes += _sizeOf(tile);
    while (_bytes > maxBytes && _cache.isNotEmpty) {
      _bytes -= _sizeOf(_cache.remove(_cache.keys.first)!);
    }
  }

  static int _sizeOf(ElevationTile tile) =>
      tile is ElevationFound ? tile.bytes.length : _absentBytes;

  Future<ElevationTile> _fetch(String url) async {
    HttpClientRequest? request;
    Future<ElevationTile> receive() async {
      final sent = request = await _client.getUrl(Uri.parse(url));
      final response = await sent.close();
      final status = response.statusCode;
      // Open sea, for one.
      if (status == HttpStatus.notFound || status == HttpStatus.noContent) {
        await response.timeout(timeout).drain<void>();
        return const ElevationAbsent();
      }

      final type = response.headers.contentType;
      if (status != HttpStatus.ok || type?.primaryType != 'image') {
        debugPrint('ElevationLoader: no image, status $status');
        unawaited(response.listen(null).cancel());
        return const ElevationUnavailable();
      }

      final body = BytesBuilder(copy: false);
      final clock = Stopwatch()..start();
      // Once the answer has begun, aborting the request does nothing: only
      // leaving this loop hangs up, and frees the connection. The stream's
      // timeout is for a body that stalls, the clock for one that trickles.
      await for (final chunk in response.timeout(timeout)) {
        body.add(chunk);
        if (body.length > _maxTileBytes || clock.elapsed > timeout) {
          debugPrint('ElevationLoader: tile too large or too slow');
          return const ElevationUnavailable();
        }
      }
      return ElevationFound(
        body.takeBytes(),
        cacheControl:
            response.headers[HttpHeaders.cacheControlHeader]?.join(', ') ??
            'public, max-age=86400',
        contentType: type!.mimeType,
      );
    }

    try {
      return await receive().timeout(timeout);
    } catch (e) {
      request?.abort();
      // The message of an HTTP error carries the address, so only its kind.
      debugPrint('ElevationLoader: fetch failed (${e.runtimeType})');
      return const ElevationUnavailable();
    }
  }
}
