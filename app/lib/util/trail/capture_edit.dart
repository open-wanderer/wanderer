import 'dart:io';

import 'package:collection/collection.dart';
import 'package:path/path.dart' as p;
import 'package:wanderer/models/tag.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/waypoint.dart';
import 'package:wanderer/store/app_photo_paths.dart';
import 'package:wanderer/store/local_photo_store.dart';
import 'package:wanderer/util/local/id.dart';

const _paths = ListEquality<String>();
const _tags = SetEquality<String>();

List<Waypoint> captureWaypoints(Trail trail) =>
    trail.expand?.waypointsViaTrail ?? const [];

Iterable<String> capturePicks(Trail trail) sync* {
  yield* trail.localPhotos;
  for (final point in captureWaypoints(trail)) {
    yield* point.localPhotos;
  }
}

String _description(String? input) {
  final text = input?.trim() ?? '';
  // TipTap emits empty paragraphs (including a placeholder break). Do not
  // erase nonempty markup, images, or any other rich-text structure.
  return RegExp(
        r'^(?:\s|</?p>|<br\s*/?>|&nbsp;|&#160;|\u00a0)*$',
        caseSensitive: false,
      ).hasMatch(text)
      ? ''
      : text;
}

Set<String> _tagKeys(Trail trail) => {
  if (trail.expand?.tags == null)
    for (final id in trail.tags)
      if (id.isNotEmpty) 'id:$id',
  for (final Tag tag in trail.expand?.tags ?? const [])
    if (tag.id?.isNotEmpty == true)
      'id:${tag.id}'
    else if (tag.name.trim().isNotEmpty)
      'name:${tag.name.trim().toLowerCase()}',
};

bool _sameRouteFields(Trail a, Trail b) =>
    a.name == b.name &&
    (a.location ?? '') == (b.location ?? '') &&
    a.date?.millisecondsSinceEpoch == b.date?.millisecondsSinceEpoch &&
    _description(a.description) == _description(b.description) &&
    a.public == b.public &&
    a.completed == b.completed &&
    a.difficulty == b.difficulty &&
    (a.category ?? '') == (b.category ?? '') &&
    (a.subcategory ?? '') == (b.subcategory ?? '') &&
    _tags.equals(_tagKeys(a), _tagKeys(b)) &&
    a.expand?.gpxData == b.expand?.gpxData &&
    a.distance == b.distance &&
    a.elevationGain == b.elevationGain &&
    a.elevationLoss == b.elevationLoss &&
    a.duration == b.duration &&
    a.movingDuration == b.movingDuration &&
    a.lat == b.lat &&
    a.lon == b.lon &&
    a.minLat == b.minLat &&
    a.minLon == b.minLon &&
    a.maxLat == b.maxLat &&
    a.maxLon == b.maxLon;

bool _sameWaypointFields(Waypoint a, Waypoint b) =>
    (a.name ?? '') == (b.name ?? '') &&
    _description(a.description) == _description(b.description) &&
    a.lat == b.lat &&
    a.lon == b.lon &&
    a.distanceFromStart == b.distanceFromStart &&
    a.icon == b.icon &&
    a.author == b.author;

bool _samePendingWaypoint(Waypoint a, Waypoint b) =>
    a.id == b.id &&
    a.localKey == b.localKey &&
    _sameWaypointFields(a, b) &&
    _paths.equals(a.photos, b.photos) &&
    _paths.equals(a.localPhotos, b.localPhotos) &&
    _paths.equals(a.downloadedPhotos, b.downloadedPhotos) &&
    a.removedPendingPhotos.isEmpty &&
    b.removedPendingPhotos.isEmpty;

String? _serverId(String id) => id.isEmpty || isLocalId(id) ? null : id;
String _waypointKey(Waypoint point) => point.localKey ?? point.id;

bool _replayablePicks(
  List<String> existing,
  List<String> desired,
  Set<String> staged, {
  required bool replacements,
}) {
  if (desired.toSet().length != desired.length ||
      desired.length < existing.length) {
    return false;
  }
  for (final (index, path) in desired.indexed) {
    if (existing.elementAtOrNull(index) == path) continue;
    if (!staged.contains(path) || (!replacements && index < existing.length)) {
      return false;
    }
  }
  return true;
}

/// The pre-stamp queue re-reads the source paths, not the metadata it already
/// sent. Only route appends/in-place replacements and existing child photo
/// appends are proven safe. Run this against the fresh transaction row.
bool canSavePhotosDuringCapture({
  required Trail current,
  required Trail draft,
  required List<String> trailPhotos,
  required Map<String, List<String>> waypointPhotos,
  required Set<String> staged,
  required bool hasServerPhotoEdits,
}) {
  if (hasServerPhotoEdits ||
      !_sameRouteFields(current, draft) ||
      !_paths.equals(current.photos, draft.photos) ||
      !_replayablePicks(
        current.localPhotos,
        trailPhotos,
        staged,
        replacements: true,
      )) {
    return false;
  }
  final before = captureWaypoints(current);
  final after = captureWaypoints(draft);
  if (before.length != after.length ||
      before.map(_waypointKey).toSet().length != before.length) {
    return false;
  }
  for (final (index, old) in before.indexed) {
    final point = after[index];
    final key = old.localKey;
    if (key == null ||
        key.isEmpty ||
        !_samePendingWaypoint(
          old,
          point.copyWith(localPhotos: old.localPhotos),
        ) ||
        !_replayablePicks(
          old.localPhotos,
          waypointPhotos[key] ?? const [],
          staged,
          replacements: false,
        )) {
      return false;
    }
  }
  return true;
}

enum CaptureEditRefusal implements Exception {
  identity,
  queuedPhoto,
  pendingWaypoint,
  missingPhoto,
}

/// The ordinary network diff receives only addressable children. Intact
/// unstamped children are kept out of BOTH inputs, but not out of the editor.
class CaptureNetworkEdit {
  const CaptureNetworkEdit({
    required this.before,
    required this.after,
    required this.pending,
    required this.order,
    required this.newPhotoPaths,
    required this.queuedRoutePhotos,
    required this.queuedWaypointPhotos,
  });

  final Trail before;
  final Trail after;
  final Map<String, Waypoint> pending;
  final List<String> order;
  final List<String> newPhotoPaths;
  final List<String> queuedRoutePhotos;
  final Map<String, List<String>> queuedWaypointPhotos;

  bool _belongsToCapture(String key) =>
      queuedWaypointPhotos.containsKey(key) || pending.containsKey(key);

  /// Unlike legacy IDs that merely look real in a stale screen snapshot,
  /// these ordinary children came back from this editor's accepted save.
  Set<String> confirmedEditorChildIds(Trail saved) => {
    for (final point in captureWaypoints(saved))
      if (_serverId(point.id) case final id?
          when !_belongsToCapture(_waypointKey(point)))
        id,
  };

  Trail restoreEditorSelection(Trail saved) {
    final completed = {
      for (final point in captureWaypoints(saved))
        _waypointKey(point): point.copyWith(
          localPhotos: [
            ...?queuedWaypointPhotos[_waypointKey(point)],
            ...point.localPhotos,
          ],
        ),
      ...pending,
    };
    Waypoint editorIdentity(Waypoint point) =>
        _belongsToCapture(_waypointKey(point))
        ? point
        // A newly created ordinary waypoint has no capture-side entry.
        // Its returned ID becomes the editor identity after this save.
        : point.copyWith(localKey: null);
    return saved.copyWith(
      localPhotos: [...queuedRoutePhotos, ...saved.localPhotos],
      expand: saved.expand?.copyWith(
        waypointsViaTrail: [
          for (final key in order)
            if (completed.remove(key) case final point?) editorIdentity(point),
          ...completed.values.map(editorIdentity),
        ],
      ),
    );
  }
}

CaptureNetworkEdit prepareCaptureNetworkEdit({
  required Trail baseline,
  required Trail draft,
  required List<Waypoint> capturedPoints,
  required Set<String> confirmedEditorChildIds,
  required String serverId,
  required String documents,
  required String owner,
  required String localId,
  required List<String> pickedPaths,
  required List<String> liveRoutePicks,
  required List<String> removedPendingPaths,
  required String? cover,
  required bool setCover,
  required bool hasLiveCapture,
  Set<String> deliveredRouteCopies = const {},
}) {
  final captureDir = unsyncedTrailPhotoDir(documents, owner, localId);
  String? capturedPath(String path) {
    try {
      final resolved = p.normalize(resolvePhotoPath(documents, path));
      if (p.isWithin(captureDir, resolved)) return resolved;
      if (!p.isWithin(unsyncedPhotoRoot(documents), resolved)) return null;
    } on ArgumentError {
      // A malformed or non-addressable path is not a new photo.
    }
    throw CaptureEditRefusal.identity;
  }

  List<String> capturePaths(Iterable<String> paths) =>
      paths.map(capturedPath).nonNulls.toList();
  List<String> outsideCapture(Iterable<String> paths) =>
      paths.where((path) => capturedPath(path) == null).toList();
  void requireFiles(Iterable<String> paths) {
    if (paths.any((path) => !File(path).existsSync())) {
      throw CaptureEditRefusal.missingPhoto;
    }
  }

  final queuedPhotoRefusal = hasLiveCapture
      ? CaptureEditRefusal.queuedPhoto
      : CaptureEditRefusal.identity;

  Map<String, Waypoint> byKey(List<Waypoint> points) {
    final map = <String, Waypoint>{};
    final ids = <String>{};
    for (final point in points) {
      final key = _waypointKey(point);
      final id = _serverId(point.id);
      if (key.isEmpty || (id != null && !ids.add(id)) || map.containsKey(key)) {
        // Ambiguous local children must not be transformed into creates.
        throw id == null
            ? CaptureEditRefusal.pendingWaypoint
            : CaptureEditRefusal.identity;
      }
      map[key] = point;
    }
    return map;
  }

  final existing = byKey(capturedPoints);
  final before = byKey(captureWaypoints(baseline));
  final after = byKey(captureWaypoints(draft));
  final pending = <String, Waypoint>{};

  bool keptPendingPoint(Waypoint was, Waypoint now) {
    if (now.removedPendingPhotos.isEmpty) return _samePendingWaypoint(was, now);
    // The waypoint editor reports removing any local pick, even one added
    // and then removed in this draft. Only discard that removal marker if
    // it is outside the capture and isn't one of the existing photos.
    final previousPhotos = {
      for (final photo in [...was.localPhotos, ...was.downloadedPhotos])
        p.normalize(resolvePhotoPath(documents, photo)),
    };
    return _samePendingWaypoint(
      was,
      now.copyWith(
        removedPendingPhotos: [
          for (final path in now.removedPendingPhotos)
            if (capturedPath(path) != null ||
                was.photos.contains(path) ||
                previousPhotos.contains(
                  p.normalize(resolvePhotoPath(documents, path)),
                ))
              path,
        ],
      ),
    );
  }

  for (final entry in existing.entries) {
    final point = entry.value;
    if (_serverId(point.id) != null) continue;
    final was = before[entry.key];
    final now = after[entry.key];
    if (was == null ||
        now == null ||
        !_samePendingWaypoint(point, was) ||
        !keptPendingPoint(was, now)) {
      throw CaptureEditRefusal.pendingWaypoint;
    }
    pending[entry.key] = point;
  }
  if (pending.isNotEmpty) {
    final common = existing.keys
        .where((key) => before.containsKey(key) && after.containsKey(key))
        .toSet();
    final order = existing.keys.where(common.contains).toList();
    if (!_paths.equals(order, before.keys.where(common.contains).toList()) ||
        !_paths.equals(order, after.keys.where(common.contains).toList())) {
      throw CaptureEditRefusal.pendingWaypoint;
    }
  }

  // A retired pick may already have become an Asset. Unchanged references
  // are not new input, but removing/reordering them or setting one as cover
  // cannot be translated to an Asset operation without a receipt mapping.
  if (!_paths.equals(
        capturePaths(baseline.localPhotos),
        capturePaths(pickedPaths),
      ) ||
      capturePaths(removedPendingPaths).isNotEmpty ||
      (setCover && cover != null && capturedPath(cover) != null)) {
    throw queuedPhotoRefusal;
  }
  final newRoutePhotos = outsideCapture(pickedPaths).where((path) {
    // Only a still-selected, prior journal copy with an exact receipt may
    // have become an Asset. New picks and unconfirmed losses still fail.
    return !deliveredRouteCopies.contains(path) ||
        !baseline.localPhotos.contains(path) ||
        (setCover && cover == path);
  }).toList();
  requireFiles(newRoutePhotos);

  final oldWire = <String, Waypoint>{};
  final newWire = <String, Waypoint>{};
  final queuedChildPhotos = <String, List<String>>{};

  for (final entry in existing.entries) {
    final key = entry.key;
    final point = entry.value;
    final was = before[key];
    final now = after[key];
    final confirmedId = _serverId(point.id);
    if (confirmedId == null) continue;
    if (was == null ||
        (_serverId(was.id) != null && was.id != confirmedId) ||
        (now != null && _serverId(now.id) != _serverId(was.id))) {
      throw CaptureEditRefusal.identity;
    }
    recordIdDirSegment(confirmedId);
    oldWire[key] = was.copyWith(
      id: confirmedId,
      photos: point.photos,
      localPhotos: outsideCapture(was.localPhotos),
    );
    if (now == null) continue; // A proven DELETE targets this exact server ID.
    if (!_paths.equals(
          capturePaths(was.localPhotos),
          capturePaths(now.localPhotos),
        ) ||
        capturePaths(now.removedPendingPhotos).isNotEmpty) {
      throw queuedPhotoRefusal;
    }
    final picks = outsideCapture(now.localPhotos);
    requireFiles(picks);
    final removed = was.photos
        .where((photo) => !now.photos.contains(photo))
        .toSet();
    newWire[key] = now.copyWith(
      id: confirmedId,
      photos: point.photos.where((photo) => !removed.contains(photo)).toList(),
      localPhotos: picks,
    );
    queuedChildPhotos[key] = point.localPhotos;
  }

  // A new draft item really is new only if absent from both the baseline and
  // the capture witness. An existing local key with no witness is not a PUT.
  for (final entry in before.entries) {
    if (existing.containsKey(entry.key)) continue;
    if (entry.value.localKey != null ||
        !confirmedEditorChildIds.contains(entry.value.id)) {
      throw CaptureEditRefusal.identity;
    }
    recordIdDirSegment(entry.value.id);
    oldWire[entry.key] = entry.value;
  }
  for (final entry in after.entries) {
    if (existing.containsKey(entry.key)) continue;
    final point = entry.value;
    if (before.containsKey(entry.key)
        ? before[entry.key]!.id != point.id
        : _serverId(point.id) != null || !isLocalId(point.localKey ?? '')) {
      throw CaptureEditRefusal.identity;
    }
    if (capturePaths(point.localPhotos).isNotEmpty ||
        capturePaths(point.removedPendingPhotos).isNotEmpty) {
      throw CaptureEditRefusal.identity;
    }
    requireFiles(point.localPhotos);
    newWire[entry.key] = point;
  }

  Trail wire(
    Trail trail,
    Map<String, Waypoint> points,
    Iterable<String> order,
  ) => trail.copyWith(
    id: serverId,
    localPhotos: outsideCapture(trail.localPhotos),
    expand: (trail.expand ?? const TrailExpand()).copyWith(
      waypointsViaTrail: [
        for (final key in order)
          if (points[key] case final point?) point,
      ],
    ),
  );
  return CaptureNetworkEdit(
    before: wire(baseline, oldWire, before.keys),
    after: wire(draft, newWire, after.keys),
    pending: pending,
    order: after.keys.toList(),
    newPhotoPaths: newRoutePhotos,
    queuedRoutePhotos: liveRoutePicks,
    queuedWaypointPhotos: queuedChildPhotos,
  );
}
