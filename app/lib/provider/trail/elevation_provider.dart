import 'package:dio/dio.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/provider/api_provider.dart';

part 'elevation_provider.g.dart';

/// The wire value is [name].
enum ElevationDirection { dem, file }

class ElevationRecordState {
  final bool correctable;

  final bool terrain;

  final bool fileHeights;

  const ElevationRecordState({
    required this.correctable,
    required this.terrain,
    required this.fileHeights,
  });

  factory ElevationRecordState.fromJson(Map<String, dynamic> json) =>
      ElevationRecordState(
        correctable: json['correctable'] == true,
        terrain: json['terrain'] == true,
        fileHeights: json['file_heights'] == true,
      );
}

/// [record] is null when the server did not report the record.
class ElevationState {
  final bool terrainAvailable;
  final ElevationRecordState? record;

  const ElevationState({required this.terrainAvailable, this.record});

  static const unavailable = ElevationState(terrainAvailable: false);
}

/// Null also for a terrain-corrected record without heights in its file, since
/// Reset would have nothing to restore.
ElevationDirection? elevationActionFor(ElevationState state) {
  final record = state.record;
  if (!state.terrainAvailable || record == null || !record.correctable) {
    return null;
  }
  if (!record.terrain) return ElevationDirection.dem;
  if (record.fileHeights) return ElevationDirection.file;
  return null;
}

class ElevationCorrection {
  final String id;
  final double elevationGain;
  final double elevationLoss;
  final bool terrain;
  final bool fileHeights;

  const ElevationCorrection({
    required this.id,
    required this.elevationGain,
    required this.elevationLoss,
    required this.terrain,
    required this.fileHeights,
  });

  factory ElevationCorrection.fromJson(Map<String, dynamic> json) =>
      ElevationCorrection(
        id: json['id'] as String,
        elevationGain: (json['elevation_gain'] as num).toDouble(),
        elevationLoss: (json['elevation_loss'] as num).toDouble(),
        terrain: json['terrain'] == true,
        fileHeights: json['file_heights'] == true,
      );
}

/// Any failure, including the 404 of a server without the elevation routes,
/// reads as [ElevationState.unavailable], so the items stay hidden there.
/// hidden there and the minimum server version does not have to move.
@riverpod
Future<ElevationState> elevationState(
  Ref ref,
  String collection,
  String id,
) async {
  try {
    final response = await ref
        .read(apiProvider)
        .post(
          '/elevation/state',
          data: {
            'collection': collection,
            'ids': [id],
          },
        );
    final data = response.data;
    if (data is! Map<String, dynamic>) return ElevationState.unavailable;
    final records = data['records'];
    final record = records is Map<String, dynamic> ? records[id] : null;
    return ElevationState(
      terrainAvailable: data['terrain_available'] == true,
      record: record is Map<String, dynamic>
          ? ElevationRecordState.fromJson(record)
          : null,
    );
  } catch (_) {
    return ElevationState.unavailable;
  }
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
