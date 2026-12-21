import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/report.dart';
import 'package:wanderer/util/moderation/report_image.dart';

const _png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13];
const _jpeg = [0xFF, 0xD8, 0xFF, 0xE0, 0, 16, 0x4A, 0x46, 0x49, 0x46];
const _webp = [
  0x52,
  0x49,
  0x46,
  0x46,
  0x24,
  0,
  0,
  0,
  0x57,
  0x45,
  0x42,
  0x50,
  0x56,
  0x50,
];

void main() {
  group('reportImageMediaType', () {
    test('recognises JPEG, PNG and WebP by their first bytes', () {
      expect(reportImageMediaType(_jpeg)!.mimeType, 'image/jpeg');
      expect(reportImageMediaType(_png)!.mimeType, 'image/png');
      expect(reportImageMediaType(_webp)!.mimeType, 'image/webp');
    });

    test('refuses HEIC', () {
      final heic = [0, 0, 0, 0x18, ...'ftypheic'.codeUnits, 0, 0, 0, 0];
      expect(reportImageMediaType(heic), isNull);
    });

    test('refuses GIF', () {
      expect(reportImageMediaType('GIF89a......'.codeUnits), isNull);
    });

    test('refuses RIFF that is not WebP', () {
      final wave = [...'RIFF'.codeUnits, 0, 0, 0, 0, ...'WAVE'.codeUnits];
      expect(reportImageMediaType(wave), isNull);
    });

    test('refuses a WebP header that is cut short', () {
      expect(reportImageMediaType(_webp.sublist(0, 11)), isNull);
    });

    test('refuses a PNG signature that is cut short', () {
      expect(reportImageMediaType(_png.sublist(0, 7)), isNull);
    });

    test('refuses a PNG signature with one wrong byte', () {
      final broken = [..._png]..[7] = 0x0B;
      expect(reportImageMediaType(broken), isNull);
    });

    test('refuses text and no bytes at all', () {
      expect(reportImageMediaType('hello world'.codeUnits), isNull);
      expect(reportImageMediaType(const []), isNull);
    });
  });

  group('checkReportImage', () {
    late Directory dir;

    setUpAll(() => dir = Directory.systemTemp.createTempSync('report_image'));
    tearDownAll(() => dir.deleteSync(recursive: true));

    File write(String name, List<int> bytes) =>
        File('${dir.path}/$name')..writeAsBytesSync(bytes);

    Future<ReportFailure> failureOf(File file, String name) async {
      try {
        await checkReportImage(file, name: name);
      } on ReportException catch (e) {
        return e.failure;
      }
      throw StateError('the image was accepted');
    }

    test('accepts a JPEG and keeps its name and path', () async {
      final file = write('a.jpg', _jpeg);

      final image = await checkReportImage(file, name: 'a.jpg');

      expect(image.path, file.path);
      expect(image.name, 'a.jpg');
      expect(image.mediaType.mimeType, 'image/jpeg');
    });

    test('takes the media type from the content, not the name', () async {
      final image = await checkReportImage(
        write('photo.heic', _png),
        name: 'photo.heic',
      );

      expect(image.mediaType.mimeType, 'image/png');
    });

    test('refuses a file that is not an image as an image type', () async {
      expect(
        await failureOf(write('a.txt', 'hello world'.codeUnits), 'a.txt'),
        ReportFailure.imageType,
      );
    });

    test('refuses an empty file as an image type', () async {
      expect(
        await failureOf(write('empty.png', []), 'empty.png'),
        ReportFailure.imageType,
      );
    });

    test('refuses a GIF named like a JPEG', () async {
      expect(
        await failureOf(write('a.jpg', 'GIF89a......'.codeUnits), 'a.jpg'),
        ReportFailure.imageType,
      );
    });

    test('accepts exactly 10 MiB', () async {
      final bytes = List<int>.filled(kMaxReportImageBytes, 0)
        ..setRange(0, _png.length, _png);

      final image = await checkReportImage(
        write('limit.png', bytes),
        name: 'limit.png',
      );

      expect(image.mediaType.mimeType, 'image/png');
    });

    test('refuses one byte more as an image size', () async {
      final bytes = List<int>.filled(kMaxReportImageBytes + 1, 0)
        ..setRange(0, _png.length, _png);

      expect(
        await failureOf(write('over.png', bytes), 'over.png'),
        ReportFailure.imageSize,
      );
    });

    test('names the size before the type', () async {
      final bytes = List<int>.filled(kMaxReportImageBytes + 1, 0x41);

      expect(
        await failureOf(write('huge.txt', bytes), 'huge.txt'),
        ReportFailure.imageSize,
      );
    });
  });

  test('the limit is the one the server enforces', () {
    expect(kMaxReportImageBytes, 10 * 1024 * 1024);
    expect(kMaxReportCommentLength, 1000);
  });
}
