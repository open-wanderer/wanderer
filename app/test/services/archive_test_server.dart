import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// What a request to [ArchiveTestServer] looked like.
class RecordedRequest {
  RecordedRequest(this.method, this.path, this.headers);

  final String method;
  final String path;
  final Map<String, String> headers;
}

/// Loopback stand-in for `GET /api/v1/regions/world-archive`.
class ArchiveTestServer {
  ArchiveTestServer._(this._server, this.content);

  static const route = '/api/v1/regions/world-archive';

  final HttpServer _server;

  /// The bytes served as the archive.
  Uint8List content;

  /// Value of the ETag header; null sends none.
  String? etag = '"v1"';

  /// When set, every request is answered with this status and no body.
  int? fixedStatus;

  /// Every request received so far, oldest first.
  final List<RecordedRequest> requests = [];

  static Future<ArchiveTestServer> start(Uint8List content) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final archive = ArchiveTestServer._(server, content);
    server.listen(archive._handle);
    return archive;
  }

  /// Server URL as the app stores it, without the `/api/v1` suffix.
  String get serverUrl => 'http://127.0.0.1:${_server.port}';

  int get port => _server.port;

  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final headers = <String, String>{};
    request.headers.forEach((name, values) => headers[name] = values.join(','));
    requests.add(RecordedRequest(request.method, request.uri.path, headers));

    final response = request.response;
    if (request.uri.path != route) {
      response.statusCode = HttpStatus.notFound;
      return response.close();
    }
    final status = fixedStatus;
    if (status != null) {
      response.statusCode = status;
      return response.close();
    }
    if (etag != null) response.headers.set(HttpHeaders.etagHeader, etag!);
    response.headers.contentLength = content.length;
    response.add(content);
    return response.close();
  }
}
