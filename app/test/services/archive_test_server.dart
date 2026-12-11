import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// What a request to [ArchiveTestServer] looked like.
class RecordedRequest {
  RecordedRequest(this.method, this.path, this.headers);

  final String method;
  final String path;
  final Map<String, String> headers;

  String? header(String name) => headers[name.toLowerCase()];
}

/// Loopback stand-in for `GET /api/v1/regions/world-archive`.
///
/// Answers `Range` and `If-Range` the way Go's `http.ServeContent` does, and
/// can be told to misbehave in the ways a real network does.
class ArchiveTestServer {
  ArchiveTestServer._(this._server, this.content);

  static const route = '/api/v1/regions/world-archive';

  final HttpServer _server;
  final Completer<void> _closing = Completer<void>();

  /// The bytes served as the archive.
  Uint8List content;

  /// Value of the ETag header; null sends none.
  String? etag = '"v1"';

  /// When set, every request is answered with this status and no body.
  int? fixedStatus;

  /// False sends the body chunked, without a Content-Length.
  bool sendContentLength = true;

  /// Content-Length to announce instead of the real one.
  int? announcedLength;

  /// Sent as the Content-Encoding header when set.
  String? contentEncoding;

  /// Number of body bytes sent before the connection is destroyed.
  int? dropAfter;

  /// Number of body bytes sent before the server goes quiet, connection open.
  int? stallAfter;

  /// Sends the headers and then nothing, connection open.
  bool headersOnly = false;

  /// Accepts the request and never answers.
  bool silent = false;

  /// When set, an answer waits until this future completes.
  Future<void>? hold;

  /// Sent as a Set-Cookie header on every answer when set.
  String? setCookie;

  /// Answers every ranged request with 206 whatever `If-Range` says, claiming
  /// the given start, total or ETag in place of the real ones.
  ({int? start, int? total, String? etag})? forcedPartial;

  /// JSON bodies to answer other paths with, keyed by path.
  final Map<String, String> jsonRoutes = {};

  /// Every request received so far, oldest first.
  final List<RecordedRequest> requests = [];

  /// Connections the client closed while the server was holding them open
  /// ([stallAfter], [headersOnly]).
  int abortedResponses = 0;

  static Future<ArchiveTestServer> start(Uint8List content) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final archive = ArchiveTestServer._(server, content);
    server.listen(archive._handle);
    return archive;
  }

  /// Server URL as the app stores it, without the `/api/v1` suffix.
  String get serverUrl => 'http://127.0.0.1:${_server.port}';

  Future<void> close() async {
    if (!_closing.isCompleted) _closing.complete();
    await _server.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    final headers = <String, String>{};
    request.headers.forEach((name, values) => headers[name] = values.join(','));
    requests.add(RecordedRequest(request.method, request.uri.path, headers));

    final response = request.response;
    response.bufferOutput = false;
    try {
      await _answer(request, response);
    } catch (_) {
      // The client went away while the response was being written.
    }
  }

  Future<void> _answer(HttpRequest request, HttpResponse response) async {
    final json = jsonRoutes[request.uri.path];
    if (json != null) {
      response.headers.contentType = ContentType.json;
      response.write(json);
      return response.close();
    }
    if (request.uri.path != route) {
      response.statusCode = HttpStatus.notFound;
      return response.close();
    }
    if (silent) return _closing.future;
    final held = hold;
    if (held != null) await held;
    final cookie = setCookie;
    if (cookie != null) {
      response.headers.add(HttpHeaders.setCookieHeader, cookie);
    }
    final status = fixedStatus;
    if (status != null) {
      response.statusCode = status;
      return response.close();
    }

    var start = 0;
    var statusCode = HttpStatus.ok;
    var responseEtag = etag;
    String? contentRange;

    final range = request.headers.value(HttpHeaders.rangeHeader);
    final ifRange = request.headers.value(HttpHeaders.ifRangeHeader);
    final forced = forcedPartial;
    if (range != null && (forced != null || _ifRangeMatches(ifRange))) {
      final requested = RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(range);
      final first = int.tryParse(requested?.group(1) ?? '');
      if (first == null || first >= content.length) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes */${content.length}',
        );
        return response.close();
      }
      start = first;
      statusCode = HttpStatus.partialContent;
      final claimedStart = forced?.start ?? start;
      final claimedTotal = forced?.total ?? content.length;
      contentRange =
          'bytes $claimedStart-${claimedStart + content.length - start - 1}/$claimedTotal';
      responseEtag = forced?.etag ?? etag;
    }

    final body = Uint8List.sublistView(content, start);
    final headers = <String, String>{
      if (responseEtag != null) HttpHeaders.etagHeader: responseEtag,
      if (contentRange != null) HttpHeaders.contentRangeHeader: contentRange,
      if (contentEncoding != null)
        HttpHeaders.contentEncodingHeader: contentEncoding!,
      if (sendContentLength)
        HttpHeaders.contentLengthHeader: '${announcedLength ?? body.length}',
    };

    final limit = dropAfter ?? stallAfter;
    if (headersOnly || limit != null) {
      final first = headersOnly
          ? Uint8List(0)
          : body.sublist(0, min(limit!, body.length));
      return _answerThenGoQuiet(
        response,
        statusCode,
        headers,
        first,
        drop: dropAfter != null,
      );
    }

    response.statusCode = statusCode;
    headers.forEach((name, value) {
      if (name != HttpHeaders.contentLengthHeader) {
        response.headers.set(name, value);
      }
    });
    if (sendContentLength) {
      response.headers.contentLength = announcedLength ?? body.length;
    } else {
      response.headers.chunkedTransferEncoding = true;
    }
    response.add(body);
    return response.close();
  }

  /// Writes the response by hand on the raw socket, because `HttpResponse`
  /// neither sends headers without a body nor drops a connection mid-body.
  /// Sends [first] after the headers, then destroys the socket when [drop] is
  /// set and otherwise keeps it open until the server closes or the client
  /// goes away.
  Future<void> _answerThenGoQuiet(
    HttpResponse response,
    int statusCode,
    Map<String, String> headers,
    Uint8List first, {
    required bool drop,
  }) async {
    final socket = await response.detachSocket(writeHeaders: false);
    final reason = statusCode == HttpStatus.partialContent
        ? 'Partial Content'
        : 'OK';
    final head = StringBuffer('HTTP/1.1 $statusCode $reason\r\n');
    headers.forEach((name, value) => head.write('$name: $value\r\n'));
    head.write('connection: close\r\n\r\n');
    socket.add(ascii.encode(head.toString()));
    socket.add(first);
    await socket.flush();
    if (drop) {
      socket.destroy();
      return;
    }
    socket.listen(
      (_) {},
      onDone: () => abortedResponses++,
      onError: (Object _) => abortedResponses++,
      cancelOnError: true,
    );
    await _closing.future;
    socket.destroy();
  }

  /// `If-Range` holds only for an identical strong ETag.
  bool _ifRangeMatches(String? ifRange) {
    if (ifRange == null) return true;
    final current = etag;
    return current != null && !current.startsWith('W/') && ifRange == current;
  }
}
