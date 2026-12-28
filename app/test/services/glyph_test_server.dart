import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../util/region/map_cache_test_files.dart';

/// How [GlyphTestServer] answers one path instead of the usual way.
enum GlyphFault {
  /// 200 with the first half of the file.
  truncated,

  /// 200 with an HTML page.
  html,

  /// 500.
  error,

  /// Headers and the first bytes, then nothing, connection open.
  stall,
}

/// Loopback stand-in for the host of map fonts and icons.
///
/// Serves `<prefix>/glyphs/<fontstack>/<range>.pbf` and
/// `<prefix>/sprite/<light|dark>[@2x].<json|png>` for any prefix. A font stack
/// has every fourth range; the others answer 404, as a font does for ranges it
/// has no characters in.
class GlyphTestServer {
  GlyphTestServer._(this._server);

  final HttpServer _server;
  final Completer<void> _closing = Completer<void>();

  /// Every path asked for, in order, as sent (percent-encoded).
  final List<String> requests = [];

  /// Paths that are answered with a fault.
  final Map<String, GlyphFault> faults = {};

  /// Closes every connection without an answer.
  bool dropConnections = false;

  /// Called for each request before it is answered.
  void Function(String path)? onRequest;

  static Future<GlyphTestServer> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final glyphs = GlyphTestServer._(server);
    server.listen(glyphs._handle);
    return glyphs;
  }

  /// Address of a font and icon set, `prefix` telling two apart.
  String base([String prefix = '/v1']) =>
      'http://127.0.0.1:${_server.port}$prefix';

  /// What `/map/style-sources` says for [prefix].
  ({String glyphUrl, String spriteUrl}) addresses([String prefix = '/v1']) => (
    glyphUrl: '${base(prefix)}/glyphs/{fontstack}/{range}.pbf',
    spriteUrl: '${base(prefix)}/sprite',
  );

  /// Whether a glyph range is served rather than a 404.
  static bool hasRange(int index) => index % 4 == 0;

  /// The path of a glyph range, as the client sends it.
  static String glyphPath(String prefix, String fontstack, int index) =>
      '$prefix/glyphs/${Uri.encodeComponent(fontstack)}/'
      '${index * 256}-${index * 256 + 255}.pbf';

  /// The path of a sprite file such as `light@2x.png`.
  static String spritePath(String prefix, String name) =>
      '$prefix/sprite/$name';

  /// Forgets requests and faults, for a server that serves several tests.
  void reset() {
    requests.clear();
    faults.clear();
    dropConnections = false;
    onRequest = null;
  }

  Future<void> close() async {
    if (!_closing.isCompleted) _closing.complete();
    await _server.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    final path = request.uri.path;
    requests.add(path);
    onRequest?.call(path);
    final response = request.response;
    try {
      if (dropConnections) {
        (await response.detachSocket(writeHeaders: false)).destroy();
        return;
      }
      final body = _bodyFor(path);
      if (body == null) {
        response.statusCode = HttpStatus.notFound;
        return await response.close();
      }
      switch (faults[path]) {
        case GlyphFault.error:
          response.statusCode = HttpStatus.internalServerError;
          return await response.close();
        case GlyphFault.html:
          response.add(htmlPage());
        case GlyphFault.truncated:
          response.add(body.sublist(0, body.length ~/ 2));
        case GlyphFault.stall:
          response.headers.contentLength = body.length;
          response.add(body.sublist(0, 4));
          await response.flush();
          await _closing.future;
          return;
        case null:
          response.add(body);
      }
      await response.close();
    } catch (_) {
      // The client went away while the answer was being written.
    }
  }

  Uint8List? _bodyFor(String path) {
    final glyph = RegExp(r'/glyphs/([^/]+)/(\d+)-\d+\.pbf$').firstMatch(path);
    if (glyph != null) {
      final index = int.parse(glyph.group(2)!) ~/ 256;
      if (!hasRange(index)) return null;
      return glyphFile(
        Uri.decodeComponent(glyph.group(1)!),
        '${index * 256}-${index * 256 + 255}',
        glyphs: 2 + index % 7,
      );
    }
    final sprite = RegExp(r'/sprite/(\w+(@2x)?)\.(json|png)$').firstMatch(path);
    if (sprite != null) {
      return sprite.group(3) == 'png' ? pngFile() : spriteJsonFile();
    }
    return null;
  }
}
