import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/report.dart';
import 'package:wanderer/services/report_service.dart';

class _Part {
  _Part(this.headers, this.bytes);

  final String headers;
  final List<int> bytes;

  String? get name => RegExp(r'name="([^"]*)"').firstMatch(headers)?.group(1);
  String? get filename =>
      RegExp(r'filename="([^"]*)"').firstMatch(headers)?.group(1);
  String? get contentType => RegExp(
    r'content-type: ([^\r\n]*)',
    caseSensitive: false,
  ).firstMatch(headers)?.group(1);
  String get text => utf8.decode(bytes);
}

List<_Part> _parseMultipart(String contentType, List<int> body) {
  final boundary = RegExp(r'boundary=(.*)$').firstMatch(contentType)!.group(1)!;
  // Latin-1 keeps every byte as one character, so the offsets match the bytes.
  final raw = latin1.decode(body);
  final parts = <_Part>[];
  for (final chunk in raw.split('--$boundary')) {
    if (!chunk.startsWith('\r\n')) continue;
    final split = chunk.indexOf('\r\n\r\n');
    final content = chunk.substring(split + 4, chunk.length - 2);
    parts.add(_Part(chunk.substring(2, split), latin1.encode(content)));
  }
  return parts;
}

typedef _Handler = Future<ResponseBody> Function(
  RequestOptions options,
  List<_Part> parts,
);

class _Server implements HttpClientAdapter {
  _Server(this.handler);

  _Handler handler;
  final requests = <RequestOptions>[];
  final bodies = <List<_Part>>[];

  RequestOptions get last => requests.last;
  List<_Part> get parts => bodies.last;
  _Part? part(String name) => parts.where((p) => p.name == name).firstOrNull;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes = requestStream == null
        ? <int>[]
        : [for (final chunk in await requestStream.toList()) ...chunk];
    final contentType = options.headers[Headers.contentTypeHeader];
    final parts = contentType is String && contentType.contains('multipart')
        ? _parseMultipart(contentType, bytes)
        : <_Part>[];
    requests.add(options);
    bodies.add(parts);
    return handler(options, parts);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body, int status) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

ResponseBody _html(int status) => ResponseBody.fromString(
  '<html><body>Bad gateway</body></html>',
  status,
  headers: {
    Headers.contentTypeHeader: ['text/html'],
  },
);

ReportInput _input({
  ReportKind kind = ReportKind.trail,
  ReportCategory category = ReportCategory.spam,
  String comment = 'text',
  ReportImage? image,
  bool forward = false,
}) => ReportInput(
  kind: kind,
  id: 'abcdefghijklmno',
  category: category,
  comment: comment,
  image: image,
  forward: forward,
);

Future<ReportFailure> _failureOf(
  ReportService service,
  ReportInput input,
) async {
  try {
    await service.send(input);
  } on ReportException catch (e) {
    return e.failure;
  }
  throw StateError('the report was not refused');
}

void main() {
  late Directory dir;
  late _Server server;
  late ReportService service;

  setUpAll(() => dir = Directory.systemTemp.createTempSync('report_service'));
  tearDownAll(() => dir.deleteSync(recursive: true));

  setUp(() {
    server = _Server((_, _) async => _json({'id': 'reportid0000001'}, 200));
    service = ReportService(
      Dio(BaseOptions(baseUrl: 'https://server.example/api/v1'))
        ..httpClientAdapter = server,
    );
  });

  ReportImage image(List<int> bytes, {String name = 'photo.png'}) {
    final file = File('${dir.path}/$name')..writeAsBytesSync(bytes);
    return ReportImage(
      path: file.path,
      name: name,
      mediaType: DioMediaType('image', 'png'),
    );
  }

  group('send', () {
    test('puts the multipart form to the report endpoint', () async {
      await service.send(_input());

      expect(server.last.method, 'PUT');
      expect(server.last.uri.path, '/api/v1/report/form');
      expect(
        server.last.headers[Headers.contentTypeHeader],
        contains('multipart/form-data'),
      );
    });

    for (final kind in ReportKind.values) {
      for (final category in ReportCategory.values) {
        test(
          'sends ${kind.name} and ${category.name} as the server names them',
          () async {
            await service.send(_input(kind: kind, category: category));

            expect(server.part('target_kind')!.text, kind.apiValue);
            expect(server.part('target_id')!.text, 'abcdefghijklmno');
            expect(server.part('category')!.text, category.apiValue);
          },
        );
      }
    }

    test('names the kinds and categories like the web', () {
      expect(ReportKind.values.map((k) => k.apiValue), [
        'trail',
        'list',
        'summit_log',
        'comment',
        'actor',
      ]);
      expect(ReportCategory.values.map((c) => c.apiValue), [
        'spam',
        'illegal',
        'harassment',
        'sexual',
        'other',
      ]);
    });

    test('sends the comment trimmed and keeps its characters', () async {
      await service.send(
        _input(comment: '  Zu laut \u00e4\u00f6 \u{1F600}\n '),
      );

      expect(server.part('comment')!.text, 'Zu laut \u00e4\u00f6 \u{1F600}');
    });

    test('sends no attachment part without an image', () async {
      await service.send(_input());

      expect(server.part('attachment'), isNull);
      expect(server.parts.map((p) => p.name), [
        'target_kind',
        'target_id',
        'category',
        'comment',
      ]);
    });

    test('sends the image with the media type of its content', () async {
      final bytes = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3];
      await service.send(_input(image: image(bytes, name: 'photo.heic')));

      final part = server.part('attachment')!;
      expect(part.filename, 'photo.heic');
      expect(part.contentType, 'image/png');
      expect(part.bytes, bytes);
    });

    test('sends forward only when it was chosen', () async {
      await service.send(_input());
      expect(server.part('forward'), isNull);

      await service.send(_input(forward: true));
      expect(server.part('forward')!.text, 'true');
    });

    test('builds a new form for every call', () async {
      final input = _input(
        image: image([0xFF, 0xD8, 0xFF, 0xE0], name: 'a.jpg'),
      );

      await service.send(input);
      await service.send(input);

      expect(server.requests, hasLength(2));
      expect(server.part('attachment')!.bytes, [0xFF, 0xD8, 0xFF, 0xE0]);
    });

    test('allows a slow upload but not an endless one', () async {
      await service.send(_input());

      expect(server.last.sendTimeout, const Duration(minutes: 2));
      expect(server.last.receiveTimeout, const Duration(minutes: 1));
    });

    final refusals = <String, (int, Object, ReportFailure)>{
      'a duplicate': (
        400,
        {
          'data': {
            'report': {'code': 'report_duplicate'},
          },
        },
        ReportFailure.duplicate,
      ),
      'the rate limit': (
        400,
        {
          'data': {
            'report': {'code': 'report_rate_limited'},
          },
        },
        ReportFailure.rateLimited,
      ),
      'an unavailable target': (
        400,
        {
          'data': {
            'report': {'code': 'target_unavailable'},
          },
        },
        ReportFailure.unavailable,
      ),
      'own content': (
        400,
        {
          'data': {
            'report': {'code': 'own_content'},
          },
        },
        ReportFailure.ownContent,
      ),
      'an image of the wrong type': (
        400,
        {
          'data': {
            'attachment': {'code': 'validation_invalid_mime_type'},
          },
        },
        ReportFailure.imageType,
      ),
      'an image that is too large': (
        400,
        {
          'data': {
            'attachment': {'code': 'validation_file_size_limit'},
          },
        },
        ReportFailure.imageSize,
      ),
      'a body that is too large': (
        413,
        {'message': 'request_body_too_large'},
        ReportFailure.imageSize,
      ),
      'a comment that is too long': (
        400,
        {
          'data': {
            'comment': {'code': 'validation_max_text_constraint'},
          },
        },
        ReportFailure.commentLong,
      ),
      'a missing comment': (
        400,
        {
          'data': {
            'comment': {'code': 'validation_required'},
          },
        },
        ReportFailure.commentRequired,
      ),
      'a comment that is too long for the proxy': (
        400,
        {
          'message': 'invalid_params',
          'detail': [
            {
              'path': ['comment'],
              'code': 'too_big',
            },
          ],
        },
        ReportFailure.commentLong,
      ),
      'a comment that is too short for the proxy': (
        400,
        {
          'message': 'invalid_params',
          'detail': [
            {
              'path': ['comment'],
              'code': 'too_small',
            },
          ],
        },
        ReportFailure.commentRequired,
      ),
      'a comment of the wrong type for the proxy': (
        400,
        {
          'message': 'invalid_params',
          'detail': [
            {
              'path': ['comment'],
              'code': 'invalid_type',
            },
          ],
        },
        ReportFailure.commentRequired,
      ),
      'a proxy issue about another field': (
        400,
        {
          'message': 'invalid_params',
          'detail': [
            {
              'path': ['category'],
              'code': 'invalid_value',
            },
          ],
        },
        ReportFailure.generic,
      ),
      'a proxy issue after one about another field': (
        400,
        {
          'message': 'invalid_params',
          'detail': [
            {
              'path': ['category'],
              'code': 'too_big',
            },
            {
              'path': ['comment'],
              'code': 'too_small',
            },
          ],
        },
        ReportFailure.commentRequired,
      ),
      'an unknown report code': (
        400,
        {
          'data': {
            'report': {'code': 'something_new'},
          },
        },
        ReportFailure.generic,
      ),
      'a report code that comes first': (
        400,
        {
          'data': {
            'report': {'code': 'report_duplicate'},
            'comment': {'code': 'validation_required'},
          },
        },
        ReportFailure.duplicate,
      ),
      'a report code that is not text': (
        400,
        {
          'data': {
            'report': {'code': 7},
          },
        },
        ReportFailure.generic,
      ),
      'a data field that is not an object': (
        400,
        {'data': 'nothing'},
        ReportFailure.generic,
      ),
      'a detail that is not a list': (
        400,
        {'detail': 'nothing'},
        ReportFailure.generic,
      ),
      'a 401': (401, {'message': 'unauthorized'}, ReportFailure.generic),
      'a 403': (403, {'message': 'forbidden'}, ReportFailure.generic),
      'a 404': (404, {'message': 'not_found'}, ReportFailure.generic),
      'a 500': (500, {'message': 'error'}, ReportFailure.generic),
    };

    refusals.forEach((name, expected) {
      test('maps $name to ${expected.$3.name}', () async {
        server.handler = (_, _) async => _json(expected.$2, expected.$1);

        expect(await _failureOf(service, _input()), expected.$3);
      });
    });

    test('maps an HTML body to generic', () async {
      server.handler = (_, _) async => _html(400);
      expect(await _failureOf(service, _input()), ReportFailure.generic);

      server.handler = (_, _) async => _html(502);
      expect(await _failureOf(service, _input()), ReportFailure.generic);
    });

    test('maps an empty body to generic', () async {
      server.handler = (_, _) async => ResponseBody.fromString('', 400);

      expect(await _failureOf(service, _input()), ReportFailure.generic);
    });

    test('maps a connection error to generic', () async {
      server.handler = (options, _) async => throw DioException.connectionError(
        requestOptions: options,
        reason: 'unreachable',
      );

      expect(await _failureOf(service, _input()), ReportFailure.generic);
    });

    test('maps an image that is no longer there to generic', () async {
      final input = ReportInput(
        kind: ReportKind.trail,
        id: 'trail0000000001',
        category: ReportCategory.spam,
        comment: 'text',
        image: ReportImage(
          path: '${Directory.systemTemp.path}/no-such-report-image.jpg',
          name: 'gone.jpg',
          mediaType: DioMediaType('image', 'jpeg'),
        ),
      );

      expect(await _failureOf(service, input), ReportFailure.generic);
    });

    test('maps a timeout to generic', () async {
      server.handler = (options, _) async => throw DioException.receiveTimeout(
        timeout: const Duration(minutes: 1),
        requestOptions: options,
      );

      expect(await _failureOf(service, _input()), ReportFailure.generic);
    });

    test('maps a send timeout to generic', () async {
      server.handler = (options, _) async => throw DioException.sendTimeout(
        timeout: const Duration(minutes: 2),
        requestOptions: options,
      );

      expect(await _failureOf(service, _input()), ReportFailure.generic);
    });

    test('throws the cancellation, not a report exception', () async {
      final answer = Completer<ResponseBody>();
      server.handler = (_, _) => answer.future;
      final token = CancelToken();

      final sent = service.send(_input(), cancelToken: token);
      final outcome = expectLater(
        sent,
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      token.cancel('left the form');
      await outcome;
    });

    test('never puts the comment into the error text', () async {
      server.handler = (_, _) async => _json({}, 500);
      try {
        await service.send(_input(comment: 'private words'));
        fail('the report was not refused');
      } on ReportException catch (e) {
        expect(e.toString(), isNot(contains('private')));
      }
    });
  });

  group('forwardHost', () {
    Future<String> hostAnswer(ResponseBody Function() body) {
      server.handler = (_, _) async => body();
      return service.forwardHost(ReportKind.trail, 'abcdefghijklmno');
    }

    test('asks for the kind and the id', () async {
      server.handler = (_, _) async => _json({'host': 'other.example'}, 200);

      await service.forwardHost(ReportKind.summitLog, 'abcdefghijklmno');

      expect(server.last.method, 'GET');
      expect(server.last.uri.path, '/api/v1/report/forward');
      expect(server.last.uri.queryParameters, {
        'kind': 'summit_log',
        'id': 'abcdefghijklmno',
      });
    });

    test('returns the host', () async {
      expect(
        await hostAnswer(() => _json({'host': 'other.example'}, 200)),
        'other.example',
      );
    });

    test('returns an empty string for an empty host', () async {
      expect(await hostAnswer(() => _json({'host': ''}, 200)), '');
    });

    test('returns an empty string for a missing host', () async {
      expect(await hostAnswer(() => _json({}, 200)), '');
    });

    test('returns an empty string for a host that is a number', () async {
      expect(await hostAnswer(() => _json({'host': 7}, 200)), '');
    });

    test('returns an empty string for a body that is no object', () async {
      expect(await hostAnswer(() => _json(['other.example'], 200)), '');
    });

    test('returns an empty string for a 400', () async {
      expect(
        await hostAnswer(() => _json({'message': 'invalid_params'}, 400)),
        '',
      );
    });

    test('returns an empty string for a 500', () async {
      expect(await hostAnswer(() => _json({'host': 'other.example'}, 500)), '');
    });

    test('returns an empty string without a connection', () async {
      server.handler = (options, _) async => throw DioException.connectionError(
        requestOptions: options,
        reason: 'unreachable',
      );

      expect(
        await service.forwardHost(ReportKind.trail, 'abcdefghijklmno'),
        '',
      );
    });

    test('returns an empty string for a cancelled request', () async {
      final token = CancelToken()..cancel();

      expect(
        await service.forwardHost(
          ReportKind.trail,
          'abcdefghijklmno',
          cancelToken: token,
        ),
        '',
      );
    });
  });
}
