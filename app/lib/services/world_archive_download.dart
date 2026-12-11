import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show compute, debugPrint;
import 'package:path/path.dart' as p;
import 'package:wanderer/services/pmtiles_integrity.dart';
import 'package:wanderer/util/region/disk_space.dart';

/// Route of the world archive, relative to the API base URL.
const String _worldArchiveRoute = '/regions/world-archive';

/// How one call to [downloadWorldArchive] ended.
enum WorldArchiveResult {
  /// The finished, checked file is in place.
  ready,

  /// The connection ended early but bytes were gained and can be continued.
  progressed,

  /// Nothing to do right now; trying again later is fine.
  notNow,

  /// The server sent a complete pmtiles file that failed the check; it was
  /// deleted.
  unusable,
}

/// Downloads the world archive from the signed-in server to [path].
///
/// The body is written to `<path>.part`. An interrupted download continues
/// from there with `Range` and `If-Range`, as long as the server's strong ETag
/// and the total length stored in `<path>.part.json` still match; otherwise
/// the whole file is fetched again. The file gets its final name only after
/// its length matched and every tile up to zoom [worldArchiveMaxZoom] was read
/// and decoded.
///
/// Gives up on bodies above [maxBytes] and waits at most [idleTimeout] for the
/// response headers and between two chunks. Never throws; failures are logged
/// in one line and end as [WorldArchiveResult.notNow] or
/// [WorldArchiveResult.progressed].
Future<WorldArchiveResult> downloadWorldArchive(
  Dio api,
  String path, {
  required CancelToken cancelToken,
  Future<int?> Function(String path) freeSpace = freeDiskSpaceBytes,
  Duration idleTimeout = const Duration(seconds: 60),
  int maxBytes = 256 * 1024 * 1024,
}) async {
  if (await File(path).exists()) return WorldArchiveResult.ready;

  // A token of its own: cancelling it closes the connection, which dropping
  // the stream subscription alone does not.
  final request = CancelToken();
  cancelToken.whenCancel.then((_) => request.cancel()).ignore();
  final part = File('$path.part');
  final meta = File('$path.part.json');
  RandomAccessFile? sink;
  var gained = 0;
  try {
    final directory = Directory(p.dirname(path));
    await directory.create(recursive: true);

    final resume = await _loadResume(part, meta);
    if (resume != null && resume.have == resume.total) {
      return await _finish(part, meta, path);
    }

    final response = await api.get<ResponseBody>(
      _worldArchiveRoute,
      cancelToken: request,
      options: Options(
        responseType: ResponseType.stream,
        receiveTimeout: idleTimeout,
        headers: {
          HttpHeaders.acceptEncodingHeader: 'identity',
          if (resume != null) HttpHeaders.rangeHeader: 'bytes=${resume.have}-',
          if (resume != null) HttpHeaders.ifRangeHeader: resume.etag,
        },
        validateStatus: (_) => true,
      ),
    );
    final status = response.statusCode;
    final headers = response.headers;

    if (status == HttpStatus.requestedRangeNotSatisfiable) {
      await _discard(part, meta);
      return WorldArchiveResult.notNow;
    }
    if (status != HttpStatus.ok && status != HttpStatus.partialContent) {
      return WorldArchiveResult.notNow;
    }
    final encoding = headers.value(HttpHeaders.contentEncodingHeader);
    if (encoding != null && encoding.toLowerCase() != 'identity') {
      return WorldArchiveResult.notNow;
    }

    final etag = headers.value(HttpHeaders.etagHeader);
    final int start;
    final int? total;
    if (status == HttpStatus.partialContent) {
      final range = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$')
          .firstMatch(headers.value(HttpHeaders.contentRangeHeader) ?? '');
      if (resume == null ||
          range == null ||
          int.tryParse(range.group(1)!) != resume.have ||
          int.tryParse(range.group(3)!) != resume.total ||
          etag != resume.etag) {
        await _discard(part, meta);
        return WorldArchiveResult.notNow;
      }
      start = resume.have;
      total = resume.total;
    } else {
      start = 0;
      total = int.tryParse(
        headers.value(HttpHeaders.contentLengthHeader) ?? '',
      );
      if (total == 0) return WorldArchiveResult.notNow;
    }
    if (total != null && total > maxBytes) return WorldArchiveResult.notNow;

    final enough = hasEnoughSpace(
      freeBytes: await freeSpace(directory.path),
      declaredSizeBytes: total == null ? maxBytes : total - start,
    );
    if (!enough) return WorldArchiveResult.notNow;

    final RandomAccessFile out;
    if (status == HttpStatus.partialContent) {
      out = sink = await part.open(mode: FileMode.append);
    } else {
      // Resume data must never describe bytes other than the partial's.
      if (await meta.exists()) await meta.delete();
      out = sink = await part.open(mode: FileMode.write);
      if (total != null && _isStrong(etag)) {
        await meta.writeAsString(
          jsonEncode({'etag': etag, 'total': total}),
          flush: true,
        );
      }
    }

    await for (final chunk in response.data!.stream.timeout(idleTimeout)) {
      final end = start + gained + chunk.length;
      if (end > maxBytes || (total != null && end > total)) {
        await out.close();
        sink = null;
        await _discard(part, meta);
        return WorldArchiveResult.notNow;
      }
      await out.writeFrom(chunk);
      gained += chunk.length;
    }
    // The finished file is never fetched again, so the name must not point at
    // data that never reached the disk.
    await out.flush();
    await out.close();
    sink = null;

    if (total != null && start + gained != total) {
      return await _interrupted(meta, gained);
    }
    return await _finish(part, meta, path);
  } catch (e) {
    debugPrint('WorldArchive: download ended early - ${_describe(e)}');
    await _closeQuietly(sink);
    sink = null;
    return _interrupted(meta, gained);
  } finally {
    request.cancel();
    await _closeQuietly(sink);
  }
}

typedef _Resume = ({String etag, int total, int have});

/// The state a continued download starts from, or null after deleting
/// whatever is left over that cannot be continued.
Future<_Resume?> _loadResume(File part, File meta) async {
  final have = await part.exists() ? await part.length() : 0;
  if (have > 0) {
    try {
      final stored = jsonDecode(await meta.readAsString());
      if (stored is Map) {
        final etag = stored['etag'];
        final total = stored['total'];
        if (etag is String &&
            _isStrong(etag) &&
            total is int &&
            total > 0 &&
            have <= total) {
          return (etag: etag, total: total, have: have);
        }
      }
    } catch (_) {
      // Missing or unreadable resume data means starting over.
    }
  }
  await _discard(part, meta);
  return null;
}

bool _isStrong(String? etag) =>
    etag != null && etag.isNotEmpty && !etag.startsWith('W/');

Future<void> _discard(File part, File meta) async {
  if (await part.exists()) await part.delete();
  if (await meta.exists()) await meta.delete();
}

Future<void> _closeQuietly(RandomAccessFile? file) async {
  try {
    await file?.close();
  } catch (_) {}
}

Future<WorldArchiveResult> _interrupted(File meta, int gained) async {
  return gained > 0 && await meta.exists()
      ? WorldArchiveResult.progressed
      : WorldArchiveResult.notNow;
}

/// Checks the complete `.part` file and gives it its final name.
///
/// A file that fails the check is deleted. Only one that starts like a pmtiles
/// file is reported as [WorldArchiveResult.unusable]: anything else, such as
/// the login page of a public Wi-Fi, says nothing about the server's file.
Future<WorldArchiveResult> _finish(File part, File meta, String path) async {
  if (await compute(worldArchiveIsUsable, part.path)) {
    await part.rename(path);
    if (await meta.exists()) await meta.delete();
    return WorldArchiveResult.ready;
  }
  final looksLikePmtiles = await _startsWithMagic(part);
  await _discard(part, meta);
  return looksLikePmtiles
      ? WorldArchiveResult.unusable
      : WorldArchiveResult.notNow;
}

Future<bool> _startsWithMagic(File file) async {
  final handle = await file.open();
  try {
    return latin1.decode(await handle.read(7), allowInvalid: true) == 'PMTiles';
  } finally {
    await handle.close();
  }
}

String _describe(Object error) =>
    error is DioException ? error.type.name : error.runtimeType.toString();
