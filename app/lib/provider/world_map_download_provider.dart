import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:path_provider/path_provider.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/device_network_provider.dart';
import 'package:wanderer/services/world_archive_download.dart';
import 'package:wanderer/util/region/file_path.dart';

part 'world_map_download_provider.g.dart';

/// Decides when the world archive is downloaded. It is fetched silently, once
/// per device, while a user is signed in and the phone's default network is
/// unmetered Wi-Fi or Ethernet. It has no visible state.
///
/// Leaving those conditions cancels the running request; the bytes received so
/// far stay on disk.
@Riverpod(keepAlive: true)
class WorldMapDownload extends _$WorldMapDownload {
  Timer? _timer;
  CancelToken? _token;
  bool _finished = false;

  /// Wait between the conditions becoming true and the request, so the start
  /// of the app and the sign-in keep the connection for their own requests and
  /// a flapping network starts nothing.
  @visibleForTesting
  Duration get startDelay => const Duration(seconds: 10);

  @override
  void build() {
    ref.listen(authProvider, (_, _) => _evaluate(), fireImmediately: true);
    ref.listen(
      deviceNetworkProvider,
      (_, _) => _evaluate(),
      fireImmediately: true,
    );
    ref.onDispose(() {
      _timer?.cancel();
      _token?.cancel();
    });
  }

  /// Re-evaluates the conditions, for the app coming back to the foreground.
  void resume() => _evaluate();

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
      _token?.cancel();
      return;
    }
    if (_finished || _timer != null || _token != null) return;
    _timer = Timer(startDelay, _run);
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
    if (identical(_token, token)) _token = null;
    if (!ref.mounted) return;
    if (result == WorldArchiveResult.ready ||
        result == WorldArchiveResult.unusable) {
      _finished = true;
      return;
    }
    // The conditions may have come back while the request was unwinding.
    if (token.isCancelled) _evaluate();
  }
}
