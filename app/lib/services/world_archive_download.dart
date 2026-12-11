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

  /// The server sent a complete file that failed the check; it was deleted.
  unusable,
}

/// Downloads the world archive from the signed-in server to [path].
///
/// The body is written to `<path>.part` and only renamed to [path] once its
/// length matched and every tile up to zoom [worldArchiveMaxZoom] was read and
/// decoded, so a damaged file never carries the final name. Never throws;
/// failures are logged in one line and end as [WorldArchiveResult.notNow].
Future<WorldArchiveResult> downloadWorldArchive(
  Dio api,
  String path, {
  required CancelToken cancelToken,
  Future<int?> Function(String path) freeSpace = freeDiskSpaceBytes,
}) async {
  if (await File(path).exists()) return WorldArchiveResult.ready;

  // A token of its own: cancelling it closes the connection, which dropping
  // the stream subscription alone does not.
  final request = CancelToken();
  cancelToken.whenCancel.then((_) => request.cancel()).ignore();
  final partPath = '$path.part';
  RandomAccessFile? sink;
  try {
    final directory = Directory(p.dirname(path));
    await directory.create(recursive: true);

    final response = await api.get<ResponseBody>(
      _worldArchiveRoute,
      cancelToken: request,
      options: Options(
        responseType: ResponseType.stream,
        headers: {HttpHeaders.acceptEncodingHeader: 'identity'},
        validateStatus: (_) => true,
      ),
    );
    if (response.statusCode != HttpStatus.ok) return WorldArchiveResult.notNow;

    final announced = int.tryParse(
      response.headers.value(HttpHeaders.contentLengthHeader) ?? '',
    );
    if (announced == null || announced <= 0) return WorldArchiveResult.notNow;
    final enough = hasEnoughSpace(
      freeBytes: await freeSpace(directory.path),
      declaredSizeBytes: announced,
    );
    if (!enough) return WorldArchiveResult.notNow;

    sink = await File(partPath).open(mode: FileMode.write);
    var received = 0;
    await for (final chunk in response.data!.stream) {
      await sink.writeFrom(chunk);
      received += chunk.length;
    }
    await sink.flush();
    await sink.close();
    sink = null;
    if (received != announced) return WorldArchiveResult.notNow;

    if (await compute(worldArchiveIsUsable, partPath)) {
      await File(partPath).rename(path);
      return WorldArchiveResult.ready;
    }
    await File(partPath).delete();
    return WorldArchiveResult.unusable;
  } catch (e) {
    debugPrint('WorldArchive: download ended early - ${_describe(e)}');
    return WorldArchiveResult.notNow;
  } finally {
    request.cancel();
    try {
      await sink?.close();
    } catch (_) {}
  }
}

String _describe(Object error) =>
    error is DioException ? error.type.name : error.runtimeType.toString();
