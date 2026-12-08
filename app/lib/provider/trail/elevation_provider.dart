import 'package:dio/dio.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/summit_log.dart';
import 'package:wanderer/models/trail.dart';

/// The wire value is [name].
enum ElevationDirection { dem, file }

/// What the current user can do with the elevation of one stored record.
class ElevationRecordState {
  final bool correctable;

  final bool terrain;

  final bool fileHeights;

  const ElevationRecordState({
    required this.correctable,
    required this.terrain,
    required this.fileHeights,
  });
}

/// Records with an expanded author know it; search hits mark a remote author
/// with a domain.
bool trailHasLocalAuthor(Trail trail) {
  final author = trail.expand?.author;
  if (author != null) return author.isLocal;
  return trail.domain == null || trail.domain!.isEmpty;
}

/// [editable] is the caller's own edit check. A federated copy's metrics
/// belong to its origin, so only a local author's trail is correctable.
ElevationRecordState trailElevationState(
  Trail trail, {
  required bool editable,
}) => ElevationRecordState(
  correctable:
      editable &&
      trailHasLocalAuthor(trail) &&
      (trail.gpx?.isNotEmpty ?? false),
  terrain: trail.elevationDem,
  fileHeights: trail.fileHasElevation,
);

/// The menu is offered only on the user's own logs, whose author is local.
ElevationRecordState summitLogElevationState(SummitLog log) =>
    ElevationRecordState(
      correctable: log.gpx?.isNotEmpty ?? false,
      terrain: log.elevationDem,
      fileHeights: log.fileHasElevation,
    );

/// Null also for a terrain-corrected record without heights in its file, since
/// Reset would have nothing to restore.
ElevationDirection? elevationActionFor(
  ElevationRecordState record, {
  required bool terrainAvailable,
}) {
  if (!terrainAvailable || !record.correctable) return null;
  if (!record.terrain) return ElevationDirection.dem;
  if (record.fileHeights) return ElevationDirection.file;
  return null;
}

class ElevationCorrection {
  final String id;
  final double elevationGain;
  final double elevationLoss;

  const ElevationCorrection({
    required this.id,
    required this.elevationGain,
    required this.elevationLoss,
  });

  factory ElevationCorrection.fromJson(Map<String, dynamic> json) =>
      ElevationCorrection(
        id: json['id'] as String,
        elevationGain: (json['elevation_gain'] as num).toDouble(),
        elevationLoss: (json['elevation_loss'] as num).toDouble(),
      );
}

Future<ElevationCorrection> requestElevationCorrection(
  Dio api, {
  required String collection,
  required String id,
  required ElevationDirection direction,
}) async {
  final response = await api.post(
    '/elevation/correct',
    data: {'collection': collection, 'id': id, 'direction': direction.name},
  );
  return ElevationCorrection.fromJson(response.data as Map<String, dynamic>);
}

/// Server messages are never shown; only no_terrain_data gets its own text.
String elevationErrorText(AppLocalizations l18n, Object error) {
  if (error is DioException) {
    final data = error.response?.data;
    if (data is Map && data['message'] == 'no_terrain_data') {
      return l18n.elevation_no_terrain_data;
    }
  }
  return l18n.elevation_update_failed;
}
