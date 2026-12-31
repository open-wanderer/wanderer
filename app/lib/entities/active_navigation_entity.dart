import 'package:objectbox/objectbox.dart';

/// Discriminates the kind of persisted "active session" row.
///
/// `nav` is trail-based turn-by-turn navigation (this plan). `rec` is
/// reserved for a future trail-less GPS-recording mode that reuses this same
/// table without a schema migration.
enum ActiveSessionType { nav, rec }

/// ObjectBox entity persisting the single active navigation/recording
/// session. There is at most one row at a time (see `active_navigation_store`
/// helpers) — a fresh session always clears any stale prior row.
@Entity()
class ActiveNavigationEntity {
  @Id()
  int obxId = 0;

  @Transient()
  ActiveSessionType sessionType = ActiveSessionType.nav;

  int get dbSessionType => sessionType.index;

  set dbSessionType(int value) {
    sessionType = (value >= 0 && value < ActiveSessionType.values.length)
        ? ActiveSessionType.values[value]
        : ActiveSessionType.nav;
  }

  /// Nullable — present only when [sessionType] == [ActiveSessionType.nav].
  /// Not `@Unique`: nullable fields cannot carry it, and uniqueness isn't
  /// needed since read()/clear() operate on "the single row" by construction.
  @Index()
  String? trailId;

  /// Nullable, `rec`-specific — the Valhalla costing string (`'pedestrian'`
  /// or `'bicycle'`) chosen via `showTravelProfileSheet` at record start
  /// (`create_screen.dart`'s `_openRecorder`). Persisted so a
  /// resumed-after-kill recording keeps the user's chosen profile for
  /// "Follow roads" instead of silently falling back to pedestrian. Null for
  /// `nav` sessions (costing there is derived from the trail's category
  /// instead) and for a `rec` row persisted before this field existed.
  String? recordingCosting;

  /// Nullable, trail-specific (no maneuvers exist for a future `rec` session).
  int? currentManeuverIndex;

  /// Whether the user closed the message that they have arrived.
  bool arrivalDismissed;

  /// The last maneuver announced by a turn cue, so that a restart does not
  /// announce it again. Null before the first.
  int? lastCuedManeuverIndex;

  /// Whether the user muted the voice for this session. The setting stays as it
  /// is, so the next session speaks again.
  bool voiceMuted;

  /// The traveled points (`NavigationState.breadcrumb`), encoded via
  /// `PolylineUtil.encode`/`.decode`. Shared/session-agnostic field — for a
  /// future `rec` session this would be the primary payload.
  String? breadcrumbPolyline;

  List<double>? elevations;
  List<int>? timestampsUtc;

  /// Indexes of the traveled points that follow an interruption, ascending,
  /// see `isRecordingGap`. The saved track gets a new segment at each.
  ///
  /// Null for a row persisted before this field existed.
  List<int>? segmentStarts;

  /// The session's own copy of its route, as `NavigateResponse` JSON.
  ///
  /// Nullable, `nav`-specific. Resuming used to re-read the route from
  /// `TrailEntity.navCacheJson`, which only exists for a trail the account has
  /// downloaded — so navigating an undownloaded trail left nothing to resume
  /// from, and the session was dropped on relaunch. The route is session
  /// state, not library state, so it is carried here instead and a resume no
  /// longer depends on what happens to be in the library.
  ///
  /// Null for `rec` sessions (no route) and for a `nav` row persisted before
  /// this field existed, which still falls back to the trail cache.
  String? navResponseJson;

  /// The localId the draft of this session will be saved under, minted at
  /// session start. Photos taken on the way are stored under it right away, so
  /// saving the draft does not have to move them.
  ///
  /// Null for a row persisted before this field existed.
  String? draftLocalId;

  /// The waypoints added during the session, see `encodeSessionWaypoints`.
  String? waypointsJson;

  /// Where the user stood when the camera was opened; null while it is closed.
  ///
  /// Android can kill the app while the camera is in front. The photo is then
  /// fetched after the restart and placed here.
  double? pendingPhotoLat;
  double? pendingPhotoLon;

  double distanceMeters;
  double elevationGainMeters;
  double elevationLossMeters;
  int currentElapsedSeconds;
  int pausedAccumSeconds;
  bool isPaused;

  @Property(type: PropertyType.dateUtc)
  DateTime updatedAtUtc;

  ActiveNavigationEntity({
    this.obxId = 0,
    this.sessionType = ActiveSessionType.nav,
    this.trailId,
    this.recordingCosting,
    this.currentManeuverIndex,
    this.arrivalDismissed = false,
    this.lastCuedManeuverIndex,
    this.voiceMuted = false,
    this.breadcrumbPolyline,
    this.elevations,
    this.timestampsUtc,
    this.segmentStarts,
    this.navResponseJson,
    this.draftLocalId,
    this.waypointsJson,
    this.pendingPhotoLat,
    this.pendingPhotoLon,
    this.distanceMeters = 0,
    this.elevationGainMeters = 0,
    this.elevationLossMeters = 0,
    this.currentElapsedSeconds = 0,
    this.pausedAccumSeconds = 0,
    this.isPaused = false,
    required this.updatedAtUtc,
  });
}
