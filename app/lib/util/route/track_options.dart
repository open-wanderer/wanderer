/// What the trail editor knows when it decides which track options to show.
typedef TrackOptionsInput = ({
  bool online,
  bool busy,

  /// The trail keeps its captured original (a fresh recording or import).
  bool capture,

  /// The trail is saved on this device or the server. A route fresh from the
  /// planner is not: its heights already come from terrain data.
  bool persisted,

  /// The trail is on the server, so its elevation state is the stored one.
  bool onServer,

  /// "Follow roads" can be offered for a trail without a kept original.
  bool canSnapSaved,

  /// The stored record's elevation can be changed: a local author's trail
  /// with a GPX file. Only read for a trail on the server.
  bool correctable,
  bool storedTerrain,
  bool storedFileHeights,

  /// Null while the server's NodeInfo is unknown, as it is when the app
  /// started offline.
  bool? terrainAvailable,
  bool followRoads,

  /// `Trail.stagedElevationSource`.
  String? staged,
});

/// Which of the two switches show and how. Terrain heights are on while
/// "Follow roads" is: snapped points have no heights of their own.
typedef TrackOptions = ({
  bool showFollowRoads,
  bool followRoadsEnabled,
  bool showTerrain,
  bool terrain,
  bool terrainEnabled,

  /// The terrain heights can't be previewed now; the server applies them when
  /// the trail uploads.
  bool terrainOnUpload,
});

/// Offline, a switch shows only when its change needs no request: undoing a
/// snap, undoing a staged choice, or staging terrain heights for a trail that
/// is not uploaded yet, which the upload carries. A trail on the server can't
/// be saved offline at all.
TrackOptions trackOptionsFor(TrackOptionsInput i) {
  final showFollowRoads =
      (i.capture || i.canSnapSaved) && (i.online || i.followRoads);

  final terrain =
      i.followRoads ||
      i.staged == 'dem' ||
      (i.onServer && i.staged == null && i.storedTerrain);

  final bool canToggleTerrain;
  if (!(i.capture || i.persisted) || (i.onServer && !i.correctable)) {
    canToggleTerrain = false;
  } else if (i.staged != null) {
    // Undoing a staged choice restores what the editor started from.
    canToggleTerrain = true;
  } else if (terrain) {
    // Only a stored terrain correction is on without a stage; going back
    // needs the file's own heights.
    canToggleTerrain = i.online && i.storedFileHeights;
  } else {
    canToggleTerrain = i.terrainAvailable != false && (i.online || !i.onServer);
  }

  return (
    showFollowRoads: showFollowRoads,
    followRoadsEnabled: !i.busy,
    showTerrain: i.followRoads ? showFollowRoads : canToggleTerrain,
    terrain: terrain,
    terrainEnabled: !i.busy && !i.followRoads,
    terrainOnUpload:
        !i.online && !i.onServer && !i.followRoads && i.staged == 'dem',
  );
}
