import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:geolocator/geolocator.dart' as geo;
import 'package:tracelet/tracelet.dart' as tl;
import 'package:wanderer/provider/foreground_position_stream_provider.dart'
    show LocationMarkerPosition;
import 'package:wanderer/services/notification_icon.dart';
import 'package:wanderer/services/rest_detector.dart';

/// Seed [geo.Position] for [TraceletPositionSource.start] from an
/// already-resolved marker position. Altitude/speed aren't tracked by
/// [LocationMarkerPosition], so they're zeroed rather than left stale.
geo.Position seedPositionFrom(LocationMarkerPosition pos) => geo.Position(
  latitude: pos.latitude,
  longitude: pos.longitude,
  altitude: 0,
  altitudeAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
  heading: pos.heading ?? 0,
  headingAccuracy: pos.headingAccuracy ?? 0,
  accuracy: pos.accuracy,
  timestamp: DateTime.now(),
);

/// Whether [pos] carries a real altitude, as opposed to the "no altitude"
/// placeholder both [seedPositionFrom] and geolocator express as
/// `altitude == 0` with `altitudeAccuracy == 0`. Every consumer that anchors
/// or diffs elevation must ask this — anchoring on a fabricated 0 turns the
/// next real reading into a full-absolute-altitude climb (see the
/// `recording-elevation-gain-jump` debug session).
///
/// Not `altitudeAccuracy > 0` alone: Android reports vertical accuracy only on
/// API 26+, and this app supports API 21+, so that would disable elevation
/// tracking outright on older devices.
bool hasUsableAltitude(geo.Position pos) =>
    pos.altitude.isFinite && (pos.altitudeAccuracy > 0 || pos.altitude != 0);

/// Bridges tracelet's location engine into a [geo.Position] stream, so the
/// navigation screen's existing consumers stay type-compatible.
///
/// One stream drives both recording/stats and the live UI, via two profiles
/// swapped live with [setForeground] as the app foregrounds/backgrounds (on
/// Android only).
///
/// Lifecycle: [start] once in initState, [setForeground] from
/// `didChangeAppLifecycleState`, [dispose] in dispose().
class TraceletPositionSource {
  final _controller = StreamController<geo.Position>.broadcast();
  final _restController = StreamController<RestChange>.broadcast();
  StreamSubscription<tl.Location>? _locationSub;

  late final _restDetector = RestDetector((change) {
    if (!_restController.isClosed) _restController.add(change);
  });
  Timer? _restTimer;

  String? _notificationTitle;
  String? _notificationText;

  /// Profile last applied via [setForeground], so [setNotificationText] can
  /// re-apply the *current* one instead of demoting a backgrounded session
  /// back to continuous tracking.
  bool _foreground = true;

  Stream<geo.Position> get stream => _controller.stream;

  /// The app's sole "is the user resting" signal, see [RestDetector]. A change
  /// is delivered before the position that caused it.
  Stream<RestChange> get restStream => _restController.stream;

  /// Keeps GPS on for the whole session, in BOTH profiles.
  ///
  /// tracelet can only tell the app about a rest by also turning GPS off, and
  /// it wakes up too late or not at all: on iOS the walk after a rest of 10
  /// seconds was missing, on Android it was missing while the app was open. So
  /// it must never report one, and [RestDetector] finds the rests.
  ///
  /// The `speed` mode ignores `disableStopDetection`, hence the delay no
  /// session reaches. The `accelerometer` mode honours that switch, but can
  /// hand our distance filter to iOS. A resting phone then gets no positions at
  /// all, which is one of the conditions for iOS to suspend the app.
  ///
  /// `isMoving` starts the session with GPS on instead of waiting for a first
  /// movement. The motion activity updates need a permission that is stripped
  /// from the merged Android manifest.
  ///
  /// Both profiles must name all of this: a preset brings its own motion
  /// settings, and `setConfig` keeps earlier values for whatever is left out.
  static const _motionConfig = tl.MotionConfig(
    motionDetectionMode: tl.MotionDetectionMode.speed,
    speedStationaryDelay: 365 * 24 * 60 * 60, // seconds
    disableMotionActivityUpdates: true,
    isMoving: true,
  );

  /// Pedestrian-tuned rejection of bad fixes, shared by BOTH profiles.
  ///
  /// tracelet's own defaults are vehicle-scale — `maxImpliedSpeed: 80` (288
  /// km/h) and `trackingAccuracyThreshold: 100` m can never be tripped by a
  /// walker, and the default `policy: adjust` *corrects and records* a
  /// breaching fix rather than dropping it. Left at those defaults, multipath
  /// spikes in a street canyon land in the breadcrumb verbatim and the saved
  /// track becomes a starburst — see the `recording-gps-jitter-still` debug
  /// session.
  ///
  /// One constant, not two literals, because the profiles inherit *different*
  /// filters from their presets: `highAccuracy` enables the Kalman filter,
  /// `balanced` disables it, so a backgrounded (screen-off) recording used to
  /// silently lose GPS smoothing. Sharing the object is what keeps them from
  /// drifting apart again.
  ///
  /// 30 m rather than a tighter urban ceiling: most recording happens outdoors
  /// in non-urban terrain, where conifer canopy and gorges routinely report
  /// 15–25 m, and dropping those would empty the track instead of cleaning it.
  /// The accuracy ceiling is the weaker of the two gates anyway — multipath
  /// spikes frequently report optimistic accuracy — so [maxImpliedSpeed] is
  /// what actually catches them: 15 m/s (54 km/h) clears a fast bike descent
  /// while rejecting the hundreds-of-km/h teleports jitter produces.
  static const _locationFilter = tl.LocationFilter(
    trackingAccuracyThreshold: 30, // m
    maxImpliedSpeed: 15, // m/s (~54 km/h)
    policy: tl.LocationFilterPolicy.ignore, // drop, don't "adjust" and record
    rejectMockLocations: true,
    useKalmanFilter: true,
  );

  /// The foreground profile, with this instance's notification wording.
  tl.Config _foregroundConfig() =>
      _foregroundConfigFor(_notificationTitle!, _notificationText!);

  /// Continuous tracking with a 3 m distance filter while moving.
  ///
  /// Nested configs are chained via their own `copyWith` — replacing
  /// `geo`/`android` wholesale drops the preset's other tuned values.
  ///
  /// `distanceFilter` was 0.0 (deleting the preset's own 5 m gate), which let
  /// every multipath-perturbed fix be recorded while the user stood still. 3 m
  /// is deliberately below the preset's 5 m: the larger gate risks
  /// chord-shortcutting tight switchbacks, the same failure that got the
  /// CONV-05 distance gate removed. Note this filters at *acquisition*
  /// against the last recorded fix — it is not the measurement-time
  /// `thresholdXY_m` gate, which is load-bearing for elevation and untouched.
  ///
  /// Dead reckoning is switched off: the `highAccuracy` preset turns it on,
  /// and with a 0 s activation delay it engages the moment GPS degrades —
  /// precisely the street-canyon case — where handheld pedestrian IMU
  /// estimation drifts and adds to the jitter it is meant to bridge.
  ///
  /// Static, taking the notification wording, so [ensureReady] can build the
  /// identical config before any instance exists.
  static tl.Config _foregroundConfigFor(
    String notificationTitle,
    String notificationText,
  ) => tl.Config.highAccuracy().copyWith(
    geo: tl.Config.highAccuracy().geo.copyWith(
      distanceFilter: 3.0,
      enableDeadReckoning: false,
      filter: _locationFilter,
    ),
    motion: _motionConfig,
    app: const tl.AppConfig(stopOnTerminate: false),
    android: tl.Config.highAccuracy().android.copyWith(
      foregroundService: _foregroundServiceConfigFor(
        notificationTitle,
        notificationText,
      ),
    ),
  );

  /// Battery-conscious profile for while the app is backgrounded.
  ///
  /// Keeps its own 5 m distance filter (battery), but takes the same
  /// [_locationFilter] as the foreground so a screen-off recording is filtered
  /// and Kalman-smoothed identically — the `balanced` preset disables Kalman.
  tl.Config _backgroundConfig() =>
      _backgroundConfigFor(_notificationTitle!, _notificationText!);

  static tl.Config _backgroundConfigFor(
    String notificationTitle,
    String notificationText,
  ) => tl.Config.balanced().copyWith(
    geo: tl.Config.balanced().geo.copyWith(
      desiredAccuracy: tl.DesiredAccuracy.high,
      distanceFilter: 5.0,
      filter: _locationFilter,
    ),
    motion: _motionConfig,
    app: const tl.AppConfig(stopOnTerminate: false),
    android: tl.Config.balanced().android.copyWith(
      foregroundService: _foregroundServiceConfigFor(
        notificationTitle,
        notificationText,
      ),
    ),
  );

  /// Both profiles, for tests that pin their settings.
  @visibleForTesting
  static ({tl.Config foreground, tl.Config background}) get profiles => (
    foreground: _foregroundConfigFor('', ''),
    background: _backgroundConfigFor('', ''),
  );

  static tl.ForegroundServiceConfig _foregroundServiceConfigFor(
    String notificationTitle,
    String notificationText,
  ) => tl.ForegroundServiceConfig(
    channelId: 'wanderer_tracking',
    channelName: 'Wanderer Tracking',
    notificationTitle: notificationTitle,
    notificationText: notificationText,
    notificationSmallIcon: androidNotificationIcon,
  );

  Future<void> start({
    required String notificationTitle,
    required String notificationText,
    geo.Position? seed,
  }) async {
    _notificationTitle = notificationTitle;
    _notificationText = notificationText;
    _locationSub = tl.Tracelet.onLocation(_onLocation);

    // Emit the caller's fix immediately so the live marker isn't blank through
    // tracelet's cold GPS acquisition; overwritten by the first `_onLocation`.
    if (seed != null && !_controller.isClosed) {
      _emit(seed);
    }

    await ensureReady(
      notificationTitle: notificationTitle,
      notificationText: notificationText,
    );
    await tl.Tracelet.start();
  }

  /// Brings tracelet's native SDK to its `ready` state with the foreground
  /// profile, without subscribing to anything or starting a session.
  ///
  /// This is a precondition for reading tracelet's store, not just for
  /// tracking: the native SDK answers `getLocations()` with an empty list until
  /// `ready()` has run in the current process, and does so as an ordinary
  /// success rather than an error. A relaunch after the process was killed is a
  /// fresh process, so `session_gap_backfill.dart` has to ready the SDK itself
  /// before it can see the fixes recorded while the app was dead.
  ///
  /// Idempotent in practice — every recording after the first in a process
  /// calls `ready()` again through [start] — but not free: with a session
  /// enabled natively, `ready()` re-enters it.
  static Future<void> ensureReady({
    required String notificationTitle,
    required String notificationText,
  }) async {
    // Must happen before the service exists: on Android 13+ the
    // foreground-service notification is suppressed without
    // POST_NOTIFICATIONS, and granting it later doesn't surface the running
    // service's notification retroactively.
    await _ensureNotificationPermission();

    await tl.Tracelet.ready(
      _foregroundConfigFor(notificationTitle, notificationText),
    );
  }

  /// Best-effort POST_NOTIFICATIONS request; a no-op below Android 13 and on
  /// iOS. Failures are swallowed: a denied permission costs visibility of the
  /// foreground-service notification, never the recording itself.
  static Future<void> _ensureNotificationPermission() async {
    if (!Platform.isAndroid) return;
    try {
      await FlutterLocalNotificationsPlugin()
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission();
    } catch (_) {}
  }

  /// Swaps between the foreground and background profiles. The foreground
  /// service and the session survive the swap, but the native pipeline does
  /// not: tracelet's `setConfig()` restarts it in place (stop, then resume)
  /// whenever a location or motion key changes, which these two profiles do on
  /// every swap (accuracy, distance filter, update interval).
  ///
  /// Not on iOS, which keeps the foreground profile throughout. With the "While
  /// Using" permission, iOS only honours location updates that were started
  /// while the app was open. Restarting them on the way to the background got
  /// the app suspended seconds later, and the rest of the walk was missing. The
  /// swap would save little there: both profiles ask for the same accuracy, and
  /// in `speed` mode tracelet does not pass the distance filter on to iOS.
  Future<void> setForeground(bool foreground) async {
    if (Platform.isIOS) return;
    _foreground = foreground;
    await tl.Tracelet.setConfig(
      foreground ? _foregroundConfig() : _backgroundConfig(),
    );
  }

  /// Rewrites the running session's notification body, leaving the tracking
  /// profile untouched. The notification names the trail, which can still be
  /// resolving when [start] fires. A no-op before [start].
  Future<void> setNotificationText(String text) async {
    if (_locationSub == null || _notificationText == text) return;
    _notificationText = text;
    await tl.Tracelet.setConfig(
      _foreground ? _foregroundConfig() : _backgroundConfig(),
    );
  }

  void _onLocation(tl.Location location) {
    if (_controller.isClosed) return;
    final c = location.coords;
    _emit(
      geo.Position(
        latitude: c.latitude,
        longitude: c.longitude,
        altitude: c.altitude,
        altitudeAccuracy: c.altitudeAccuracy,
        speed: c.speed,
        speedAccuracy: c.speedAccuracy,
        heading: c.heading,
        headingAccuracy: c.headingAccuracy,
        accuracy: c.accuracy,
        timestamp: DateTime.now(),
      ),
    );
  }

  void _emit(geo.Position pos) {
    // Before the position goes out, so that one ending a rest is recorded.
    _restDetector.addPosition(
      latitude: pos.latitude,
      longitude: pos.longitude,
      speed: pos.speed,
      accuracy: pos.accuracy,
      at: DateTime.now(),
    );
    _controller.add(pos);

    _restTimer?.cancel();
    final deadline = _restDetector.deadline;
    if (deadline == null) return;
    _restTimer = Timer(
      deadline.difference(DateTime.now()),
      // Not the current time: a timer that fires a moment early would find the
      // deadline not reached yet, and nothing would check again.
      () => _restDetector.check(deadline),
    );
  }

  /// Tear down the Dart-side listeners but leave the native session running,
  /// for when the screen goes away mid-recording (task swiped off recents,
  /// route popped). `stopOnTerminate: false` keeps tracelet recording through
  /// it; the startup reconciliation in `main.dart` then owns the session,
  /// resuming it or calling [stopOrphanedTracking].
  Future<void> detach() async {
    await _locationSub?.cancel();
    _locationSub = null;
    _restTimer?.cancel();
    _restTimer = null;
    await _controller.close();
    await _restController.close();
  }

  /// Tear down everything, native tracking session included. Only correct when
  /// the session is genuinely over — use [detach] otherwise.
  Future<void> dispose() async {
    await detach();
    await tl.Tracelet.stop();
  }

  /// Whether a native tracking session is currently running — true after the
  /// app process was killed while `stopOnTerminate: false` kept tracelet
  /// recording, so relaunching should drop straight back into the live session
  /// rather than offering a resume prompt. False when the state can't be read.
  static Future<bool> isTracking() async {
    try {
      return (await tl.Tracelet.getState()).enabled;
    } catch (_) {
      return false;
    }
  }

  /// Best-effort stop of a session left running by a killed app process. When
  /// the persisted session row is dropped rather than resumed, nothing else
  /// ever tells the native service to stop. Called from the startup
  /// reconciliation in `main.dart`; a no-op when nothing is running.
  static Future<void> stopOrphanedTracking() async {
    try {
      await tl.Tracelet.stop();
    } catch (_) {}
  }
}
