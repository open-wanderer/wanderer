import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:path_provider/path_provider.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/device_network_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/services/world_archive_download.dart';
import 'package:wanderer/util/region/file_path.dart';

part 'world_map_download_provider.g.dart';

/// Pause after an attempt that failed or found no archive.
const _pauseAfterFailure = Duration(minutes: 15);

/// Pause after an attempt that was interrupted but gained data.
const _pauseAfterProgress = Duration(minutes: 1);

/// Decides when the world archive is downloaded. It is fetched silently, once
/// per device, while a user is signed in and the phone's default network is
/// unmetered Wi-Fi or Ethernet. It has no visible state.
///
/// Leaving those conditions cancels the running request; the bytes received so
/// far stay on disk. A failed attempt is repeated after a pause that lives in
/// memory, so every start of the app tries once. The archive belongs to the
/// device: signing out or switching the account neither removes nor repeats
/// it.
@Riverpod(keepAlive: true)
class WorldMapDownload extends _$WorldMapDownload {
  Timer? _timer;
  CancelToken? _token;
  bool _finished = false;

  // Kept as a point in time because timers stand still while the phone sleeps.
  DateTime? _pauseUntil;

  /// Wait between the conditions becoming true and the request, so the start
  /// of the app and the sign-in keep the connection for their own requests and
  /// a flapping network starts nothing.
  @visibleForTesting
  Duration get startDelay => const Duration(seconds: 10);

  /// The current time, for the pauses.
  @visibleForTesting
  DateTime now() => DateTime.now();

  @override
  void build() {
    ref.listen(authProvider, (_, _) => _evaluate(), fireImmediately: true);
    ref.listen(
      deviceNetworkProvider,
      (_, _) => _evaluate(),
      fireImmediately: true,
    );
    // The online status is a reason to try again, not a condition: the
    // attempt goes through the shared client, whose answer or failure updates
    // the status itself.
    ref.listen(onlineStatusProvider, (previous, online) {
      if (previous != false || !online || _token != null) return;
      if (_pauseUntil == null) return;
      _pauseUntil = null;
      _plan();
    });
    ref.onDispose(() {
      _timer?.cancel();
      _token?.cancel();
    });
  }

  /// Plans the next attempt again, for the app coming back to the foreground.
  void resume() {
    _timer?.cancel();
    _timer = null;
    _evaluate();
  }

  /// One download attempt; replaced in tests.
  @visibleForTesting
  Future<WorldArchiveResult> attempt(CancelToken token) async {
    final documents = await getApplicationDocumentsDirectory();
    return downloadWorldArchive(
      ref.read(apiProvider),
      worldArchivePath(documents.path),
      cancelToken: token,
    );
  }

  // A loading auth state counts as signed out: `Auth.logout()` sets it as its
  // first statement, so the request is cancelled before the cookie jar is
  // cleared.
  bool get _allowed {
    final auth = ref.read(authProvider);
    final network = ref.read(deviceNetworkProvider);
    return !auth.isLoading &&
        auth.value != null &&
        (network?.unmeteredWifi ?? false);
  }

  void _evaluate() {
    if (!_allowed) {
      _timer?.cancel();
      _timer = null;
      _pauseUntil = null;
      _token?.cancel();
      return;
    }
    if (_timer == null) _plan();
  }

  void _plan() {
    _timer?.cancel();
    _timer = null;
    if (_finished || _token != null || !_allowed) return;
    final rest = _pauseUntil?.difference(now()) ?? Duration.zero;
    _timer = Timer(rest > startDelay ? rest : startDelay, _run);
  }

  Future<void> _run() async {
    _timer = null;
    final token = CancelToken();
    _token = token;
    var result = WorldArchiveResult.notNow;
    try {
      result = await attempt(token);
    } catch (e) {
      debugPrint('WorldMapDownload: attempt failed - ${e.runtimeType}');
    }
    final cancelled = token.isCancelled;
    if (identical(_token, token)) _token = null;
    if (!ref.mounted) return;
    if (result == WorldArchiveResult.ready ||
        result == WorldArchiveResult.unusable) {
      _finished = true;
      return;
    }
    if (!cancelled) {
      _pauseUntil = now().add(
        result == WorldArchiveResult.progressed
            ? _pauseAfterProgress
            : _pauseAfterFailure,
      );
    }
    _plan();
  }
}
