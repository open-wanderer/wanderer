import 'dart:io';

import 'package:dio/dio.dart';
import 'package:wanderer/models/report.dart';

/// Size the server accepts for a report's image.
const kMaxReportImageBytes = 10485760;

const _pngSignature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

// The server checks what a file contains, so the media type is read from the
// first bytes as well. A picker may keep a name whose extension does not match
// the content.
const _headerLength = 12;

/// The media type of an image the server accepts, read from its [firstBytes],
/// or null for anything else.
DioMediaType? reportImageMediaType(List<int> firstBytes) {
  final b = firstBytes;
  if (b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) {
    return DioMediaType('image', 'jpeg');
  }
  if (b.length >= _pngSignature.length &&
      _pngSignature.indexed.every((e) => b[e.$1] == e.$2)) {
    return DioMediaType('image', 'png');
  }
  if (b.length >= _headerLength &&
      _ascii(b, 0, 'RIFF') &&
      _ascii(b, 8, 'WEBP')) {
    return DioMediaType('image', 'webp');
  }
  return null;
}

bool _ascii(List<int> bytes, int offset, String text) {
  for (var i = 0; i < text.length; i++) {
    if (bytes[offset + i] != text.codeUnitAt(i)) return false;
  }
  return true;
}

/// Checks [file] without reading more than its first bytes, so a large file
/// that is refused never reaches memory.
///
/// Throws a [ReportException] with [ReportFailure.imageSize] or
/// [ReportFailure.imageType].
Future<ReportImage> checkReportImage(File file, {required String name}) async {
  if (await file.length() > kMaxReportImageBytes) {
    throw const ReportException(ReportFailure.imageSize);
  }
  final head = <int>[];
  final reader = await file.open();
  try {
    head.addAll(await reader.read(_headerLength));
  } finally {
    await reader.close();
  }
  final mediaType = reportImageMediaType(head);
  if (mediaType == null) {
    throw const ReportException(ReportFailure.imageType);
  }
  return ReportImage(path: file.path, name: name, mediaType: mediaType);
}
