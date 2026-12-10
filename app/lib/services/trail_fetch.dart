import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/util/gpx/conversion.dart';
import 'package:wanderer/util/local/id.dart';

const trailReadExpand =
    'category,waypoints_via_trail,trail_share_via_trail.actor,trail_like_via_trail,tags,author';

/// Used only by offline Update, never by ordinary display. Check the raw
/// response: Trail/Waypoint.fromJson default missing photos to [], which is
/// not evidence that the server removed anything.
Future<({Trail trail, bool complete})> fetchTrailWithPhotoInventory(
  Dio api,
  String base,
  String id, {
  required CancelToken cancelToken,
}) async {
  final response = await api.get<Map<String, dynamic>>(
    '$base/trail/$id',
    queryParameters: {'expand': trailReadExpand, 'photoInventory': 'required'},
    options: _freshRead(),
    cancelToken: cancelToken,
  );
  final marker = response.headers['X-Wanderer-Photo-Inventory'];
  final json = response.data;
  if (!_isFresh(response) ||
      json == null ||
      json['id'] != id ||
      json['isLocal'] == true) {
    throw const FormatException('Invalid trail photo inventory');
  }
  final complete =
      marker != null && marker.length == 1 && marker.single == 'complete';
  if ((marker != null && !complete) || !_hasPhotoLists(json, id, complete)) {
    throw const FormatException('Incomplete trail photo inventory');
  }
  return (trail: Trail.fromJson(json), complete: complete);
}

final _recordSegment = RegExp(r'^[A-Za-z0-9_-]{1,64}$');
final _legacyFilename = RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9_.-]*\.[A-Za-z0-9]+$');
final _pocketBaseFilename = RegExp(r'_[a-z0-9]{10}\.[A-Za-z0-9.]+$');
// The historical Wanderer collections with inline FileFields. These are
// wire identifiers, not app database ids or a server capability probe.
const _legacyCollections = {
  'trails': 'e864strfxo14pm4',
  'waypoints': 'goeo2ubp103rzp9',
};

bool _hasPhotoLists(Map<String, dynamic> trail, String id, bool complete) {
  final expand = trail['expand'];
  if (expand is! Map || expand['waypoints_via_trail'] is! List) return false;
  final waypoints = expand['waypoints_via_trail'] as List;
  final ids = <String>{};
  final records = [trail];
  for (final waypoint in waypoints) {
    if (waypoint is! Map<String, dynamic> || waypoint['trail'] != id) {
      return false;
    }
    final key = waypoint['id'];
    if (key is! String ||
        !_recordSegment.hasMatch(key) ||
        isLocalId(key) ||
        !ids.add(key)) {
      return false;
    }
    records.add(waypoint);
  }

  var hasPocketBaseFilename = false;
  for (final record in records) {
    final photos = record['photos'];
    if (photos is! List ||
        photos.any((photo) => photo is! String || photo.trim().isEmpty)) {
      return false;
    }
    final isTrail = identical(record, trail);
    final childExpand = record['expand'];
    if (complete) {
      // If the response includes the underlying links, do not accept a
      // contradictory photos projection as permission to prune.
      final field = isTrail ? 'trail' : 'waypoint';
      final relation = '${field}_assets_via_$field';
      if (childExpand is Map && childExpand.containsKey(relation)) {
        final links = childExpand[relation];
        if (links is! List || links.length != photos.length) {
          return false;
        }
        for (var i = 0; i < photos.length; i++) {
          if (!_resolvedLink(
            links[i],
            field,
            record['id'],
            photos[i] as String,
          )) {
            return false;
          }
        }
      }
      continue;
    }
    // Prior servers use an inline PocketBase FileField, not a relation.
    // Establish this from the native record shape and at least one filename.
    // A bare [] alone could be a best-effort asset projection, even if the
    // key is explicitly present.
    final collection = isTrail ? 'trails' : 'waypoints';
    if (record['collectionName'] != collection ||
        record['collectionId'] != _legacyCollections[collection] ||
        (childExpand is Map &&
            childExpand.keys.any(
              (key) => key.toString().contains('assets_via_'),
            )) ||
        photos.any((photo) => !_legacyFilename.hasMatch(photo as String))) {
      return false;
    }
    hasPocketBaseFilename |= photos.any(
      (photo) => _pocketBaseFilename.hasMatch(photo as String),
    );
  }
  // PocketBase truncates reverse expands at 1000. A markerless saturated
  // list cannot prove that omitted waypoints were removed.
  return complete || (hasPocketBaseFilename && waypoints.length < 1000);
}

bool _resolvedLink(Object? link, String field, Object? target, String photo) {
  if (link is! Map || link[field] != target) return false;
  final asset = link['asset'];
  final expand = link['expand'];
  final expandedAsset = expand is Map ? expand['asset'] : null;
  if (asset is! String ||
      !_recordSegment.hasMatch(asset) ||
      expandedAsset is! Map ||
      expandedAsset['id'] != asset) {
    return false;
  }
  final uri = Uri.tryParse(photo);
  if (uri == null || uri.hasAuthority || uri.hasScheme) return false;
  final file = expandedAsset['file'];
  final collection = expandedAsset['collectionId'];
  final segments = file is String && file.isNotEmpty
      ? ['api', 'v1', 'files', collection, asset, file]
      : ['api', 'v1', 'assets', asset, 'file'];
  return listEquals(uri.pathSegments, segments);
}

Options _freshRead() => Options(
  followRedirects: false,
  headers: {'Cache-Control': 'no-cache, no-store'},
);

bool _isFresh(Response<dynamic> response) {
  final age = response.headers['age'];
  return response.statusCode == 200 &&
      response.redirects.isEmpty &&
      (age == null || (age.length == 1 && int.tryParse(age.single) == 0));
}

/// Explicit refresh supplies a pinned [base] and bypasses cached GPX
/// responses too; ordinary reads keep their existing HTTP behavior.
Future<Trail> fetchTrailGpx(
  Dio api,
  Trail trail, {
  String? base,
  CancelToken? cancelToken,
}) async {
  final filename = trail.gpx;
  if (filename == null || filename.isEmpty) {
    return base == null
        ? trail
        : trail.copyWith(
            expand: trail.expand?.copyWith(gpx: null, gpxData: null),
          );
  }
  final path = base == null
      ? filename
      : Uri.encodeComponent(fileNameSegment(filename));
  final response = await api.get(
    '${base ?? ''}/files/trails/${trail.id}/$path',
    options: base == null ? null : _freshRead(),
    cancelToken: cancelToken,
  );
  final data = response.data;
  if (data is! String || (base != null && !_isFresh(response))) {
    throw Exception('No gpx data received from server');
  }
  // Sanitize third-party GPX, including nonstandard empty tags, before
  // package:gpx. Parsing a long trail must stay off the UI thread.
  final gpx = await compute(parseGpxSafely, data);
  return trail.copyWith(
    expand: (trail.expand ?? const TrailExpand()).copyWith(
      gpx: gpx,
      gpxData: data,
    ),
  );
}
