import 'package:dio/dio.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/summit_log.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/api_provider.dart';

part 'elevation_provider.g.dart';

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

/// Terrain data on the server is needed only to correct, so Reset stays
/// available without it. Null also for a terrain-corrected record without
/// heights in its file, since Reset would have nothing to restore.
ElevationDirection? elevationActionFor(
  ElevationRecordState record, {
  required bool terrainAvailable,
}) {
  if (!record.correctable) return null;
  if (!record.terrain) return terrainAvailable ? ElevationDirection.dem : null;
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

/// The key [ElevationCorrectionsInFlight] tracks a record under.
String elevationCorrectionKey(String collection, String id) =>
    '$collection/$id';

/// Records ([elevationCorrectionKey]) whose correction request is running.
/// `keepAlive` so the busy state survives the menu that started it, and every
/// menu showing the same record sees it.
@Riverpod(keepAlive: true)
class ElevationCorrectionsInFlight extends _$ElevationCorrectionsInFlight {
  @override
  Set<String> build() => {};

  /// Completes with null and sends nothing while the same record is already
  /// being corrected. Errors of the request propagate.
  Future<ElevationCorrection?> correct({
    required String collection,
    required String id,
    required ElevationDirection direction,
  }) async {
    final key = elevationCorrectionKey(collection, id);
    if (state.contains(key)) return null;
    state = {...state, key};
    try {
      return await requestElevationCorrection(
        ref.read(apiProvider),
        collection: collection,
        id: id,
        direction: direction,
      );
    } finally {
      state = {...state}..remove(key);
    }
  }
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
