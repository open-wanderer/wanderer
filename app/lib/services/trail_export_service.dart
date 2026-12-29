import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:wanderer/models/summit_log.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/trail/trail_provider.dart';
import 'package:wanderer/util/export/gpx_export.dart';
import 'package:wanderer/models/converter/fa_icon_data_converter.dart';
import 'package:wanderer/util/format.dart';
import 'package:wanderer/util/pb_filter.dart';

enum ExportFormat {
  gpx('GPX', 'application/gpx+xml'),
  geojson('GeoJSON', 'application/geo+json');

  final String label;
  final String mimeType;

  const ExportFormat(this.label, this.mimeType);
}

/// A finished export. [dispose] removes it again.
class TrailExport {
  final File file;
  final String mimeType;
  final Directory _directory;

  const TrailExport._(this.file, this.mimeType, this._directory);

  String get name => p.basename(file.path);

  Future<void> dispose() => _directory.delete(recursive: true);
}

/// Writes a trail to a file: the route alone, or a ZIP that also has its
/// photos and summit book.
class TrailExportService {
  final Dio _api;

  const TrailExportService(this._api);

  /// Throws, and leaves nothing behind, when any part can't be loaded: a file
  /// that silently lacks a photo would pass for a full copy.
  ///
  /// [photos] are those to include, out of the trail's `localPhotos` if it has
  /// any and its `photos` otherwise. [author] and [category] are names. [summitBookName] titles the CSV.
  Future<TrailExport> export(
    Trail trail, {
    required ExportFormat format,
    required List<String> photos,
    required bool summitBook,
    required String photoFolder,
    required String summitBookName,
    String? author,
    String? category,
    CancelToken? cancelToken,
  }) async {
    final gpx = (await trailWithGpxForDownload(_api, trail)).expand?.gpxData;
    if (gpx == null || gpx.isEmpty) {
      throw StateError('trail "${trail.id}" has no GPX');
    }

    final directory = await (await getTemporaryDirectory()).createTemp(
      'export',
    );
    try {
      final name = exportFileName(trail.name);
      final route = File(p.join(directory.path, '$name.${format.name}'));
      final input = GpxExportInput(
        gpx: gpx,
        name: trail.name,
        description: trail.description,
        author: author,
        date: trail.date,
        category: category,
        location: trail.location,
        waypoints: [
          for (final waypoint in trail.expand?.waypointsViaTrail ?? const [])
            (
              lat: waypoint.lat,
              lon: waypoint.lon,
              name: waypoint.name,
              description: waypoint.description,
              icon: const FaIconDataConverter().toJson(waypoint.icon),
            ),
        ],
      );
      await _writeRoute(input, format, route.path);
      if (photos.isEmpty && !summitBook) {
        return TrailExport._(route, format.mimeType, directory);
      }

      final entries = <String, String>{p.basename(route.path): route.path};
      if (summitBook) {
        final file = File(p.join(directory.path, 'summit-book.csv'));
        await file.writeAsString(await _summitBook(trail.id, cancelToken));
        entries['$name - $summitBookName.csv'] = file.path;
      }
      if (photos.isNotEmpty) {
        final paths = await _photos(trail, photos, directory, cancelToken);
        for (final (index, path) in paths.indexed) {
          var entry = '$photoFolder/${p.basename(path)}';
          if (entries.containsKey(entry)) {
            entry = '$photoFolder/${index + 1}-${p.basename(path)}';
          }
          entries[entry] = path;
        }
      }

      final zip = File(p.join(directory.path, '$name.zip'));
      await _writeZip(zip.path, entries);
      return TrailExport._(zip, 'application/zip', directory);
    } catch (_) {
      await directory.delete(recursive: true);
      rethrow;
    }
  }

  /// The [photos] of the trail as files: the copies on this device, or fresh ones in
  /// [directory].
  Future<List<String>> _photos(
    Trail trail,
    List<String> photos,
    Directory directory,
    CancelToken? cancelToken,
  ) async {
    if (trail.localPhotos.isNotEmpty) return photos;
    final origin = Uri.parse(_api.options.baseUrl).origin;
    final paths = <String>[];
    for (final (index, photo) in photos.indexed) {
      final url = trail.getFileUrl(origin, photo)!;
      // Its own folder, as names need not be unique.
      final path = p.join(
        directory.path,
        'photo$index',
        Uri.parse(url).pathSegments.last,
      );
      await _api.download(url, path, cancelToken: cancelToken);
      paths.add(path);
    }
    return paths;
  }

  Future<String> _summitBook(String trailId, CancelToken? cancelToken) async {
    final response = await _api.get(
      '/summit-log',
      queryParameters: {
        'filter': "trail='${escapePbFilterValue(trailId)}'",
        'sort': 'date',
        'perPage': -1,
      },
      cancelToken: cancelToken,
    );
    final List<dynamic> items = response.data['items'] ?? const [];
    return toCsv([
      for (final log in items.map((item) => SummitLog.fromJson(item)))
        [log.date.split(RegExp('[ T]')).first, formatHtmlAsText(log.text)],
    ]);
  }
}

// Top-level, so that the closures below capture nothing but their arguments.

Future<void> _writeRoute(
  GpxExportInput input,
  ExportFormat format,
  String path,
) => Isolate.run(() {
  final gpx = buildExportGpx(input);
  File(path).writeAsStringSync(switch (format) {
    ExportFormat.gpx => gpx,
    ExportFormat.geojson => gpxToGeoJson(gpx),
  });
});

/// Reads the files piece by piece, as the photos of a trail can be large.
Future<void> _writeZip(String path, Map<String, String> entries) =>
    Isolate.run(() async {
      final zip = ZipFileEncoder()..create(path);
      for (final MapEntry(key: name, value: source) in entries.entries) {
        await zip.addFile(File(source), name);
      }
      await zip.close();
    });
