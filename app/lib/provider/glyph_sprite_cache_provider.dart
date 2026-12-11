import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show compute, visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/models/glyph_sprite_cache_paths.dart';
import 'package:wanderer/models/map_style_sources.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/map_style_sources_provider.dart';
import 'package:wanderer/util/region/map_cache_check.dart';
import 'package:wanderer/util/region/map_cache_path.dart';

part 'glyph_sprite_cache_provider.g.dart';

/// Number of 256-codepoint glyph ranges spanning the full 0-65535 codepoint
/// space, so all 4 fontstacks are cached across the complete range set.
/// Ranges the font does not cover simply 404 and are skipped.
const int _rangeCount = 256;

/// Max concurrent downloads. Caps socket usage so warming the full
/// 4-fontstack × 256-range set does not open hundreds of connections at once.
const int _maxConcurrentDownloads = 8;

/// A pass ends after this many failed files in a row, so an unreachable host
/// costs a handful of requests instead of over a thousand.
const int _maxFailuresInRow = 8;

/// Changes when the layout of the marker file changes.
const int _markerFormat = 1;

/// The files that make up one sprite variant, keyed by the suffix the MapLibre
/// sprite loader appends to the sprite base. Both the 1x (`.json`/`.png`) and
/// 2x (`@2x.json`/`@2x.png`) pairs are cached: MapLibre Native requests the
/// pixel-ratio-appropriate pair, so a hi-dpi device fetches `@2x.json` +
/// `@2x.png`. Omitting `@2x.json` makes the offline sprite load fail on hi-dpi
/// devices ("Failed to load sprite"), dropping every map icon.
const List<String> _spriteSuffixes = <String>[
  '.json',
  '.png',
  '@2x.json',
  '@2x.png',
];

/// Resolves the on-disk layout of the shared glyph/sprite cache under
/// `<app-docs>/map_cache` — pure path construction, no network and no
/// downloads. Shared by [GlyphSpriteCache] (which then populates these paths
/// online) and `TileProxyServer.start` (which reads them to serve local-first
/// glyph/sprite requests with write-through into the same cache).
Future<GlyphSpriteCachePaths> resolveGlyphSpriteCachePaths() async {
  final docs = await getApplicationDocumentsDirectory();
  final root = p.join(docs.path, 'map_cache');
  return GlyphSpriteCachePaths(
    root: root,
    glyphBase: p.join(root, 'glyphs'),
    spriteLightBase: spriteCacheBasePath(root, dark: false),
    spriteDarkBase: spriteCacheBasePath(root, dark: true),
  );
}

/// The one shared app-wide glyph/sprite cache.
///
/// [warm] fetches every glyph range for the 4 whitelisted fontstacks plus both
/// light and dark sprite sheets into `<app-docs>/map_cache`. It can be called
/// again after a failure, can be cancelled, and is idempotent: files already
/// on disk are skipped, and once the set is complete a marker file lets later
/// calls end without looking at a single file. Every local path is built via
/// the path-safety helpers in `map_cache_path.dart`, so no operator-controlled
/// token is ever concatenated into a path.
@Riverpod(keepAlive: true)
class GlyphSpriteCache extends _$GlyphSpriteCache {
  Future<bool> _last = Future.value(true);
  bool _swept = false;

  @override
  void build() {}

  /// How long one file may take before it counts as failed.
  @visibleForTesting
  Duration get fileTimeout => const Duration(seconds: 60);

  /// Fetches what is missing. True when the set is complete afterwards. Never
  /// throws. Passes run one after the other; each uses only its own
  /// [cancelToken], or the shared client's token when it has none.
  Future<bool> warm({CancelToken? cancelToken}) {
    final pass = _last.then((_) => _pass(cancelToken));
    _last = pass;
    return pass;
  }

  Future<bool> _pass(CancelToken? token) async {
    try {
      final sources = await loadMapStyleSources(
        read: ref.read,
        invalidate: ref.invalidate,
      );
      if (sources == null) return false;

      final paths = await resolveGlyphSpriteCachePaths();
      final root = paths.root;
      final markerFile = File(p.join(root, 'glyphs', '.complete'));
      final marker =
          '$_markerFormat\n${sources.glyphUrl}\n${sources.spriteUrl}\n';
      if (await _readText(markerFile) == marker) return true;

      if (!_swept) {
        await compute(removeIncompleteMapCacheFiles, root);
        _swept = true;
      }

      final jobs = _jobs(root, sources);
      final missing = await _readMissingManifest(root);
      final newMisses = <String>{};
      final done = await _runPooled(
        ref.read(apiProvider),
        jobs,
        token,
        missing,
        newMisses,
      );
      await _appendMissingManifest(root, newMisses);
      if (done < jobs.length) return false;

      await markerFile.parent.create(recursive: true);
      await markerFile.writeAsString(marker);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// The full download job list (glyphs + both sprite variants). Every local
  /// path comes from map_cache_path.dart — never string-concatenated.
  List<_DownloadJob> _jobs(String root, MapStyleSources sources) {
    final jobs = <_DownloadJob>[];

    for (final fontstack in allowedFontstacks) {
      for (var i = 0; i < _rangeCount; i++) {
        final start = i * 256;
        final range = '$start-${start + 255}';
        // {fontstack} carries spaces — encode only for the REMOTE fetch URL; the
        // on-disk directory keeps the literal name so file:// substitution
        // matches at render time.
        final url = sources.glyphUrl
            .replaceAll('{fontstack}', Uri.encodeComponent(fontstack))
            .replaceAll('{range}', range);
        jobs.add(
          _DownloadJob(
            url: url,
            localPath: glyphCacheFilePath(root, fontstack, range),
            isComplete: isCompleteGlyphFile,
          ),
        );
      }
    }

    for (final dark in <bool>[false, true]) {
      final localBase = spriteCacheBasePath(root, dark: dark);
      final remoteBase = '${sources.spriteUrl}/${dark ? 'dark' : 'light'}';
      for (final suffix in _spriteSuffixes) {
        final localPath = '$localBase$suffix';
        jobs.add(
          _DownloadJob(
            url: '$remoteBase$suffix',
            localPath: localPath,
            isComplete: (bytes) =>
                isCompleteSpriteFile(p.basename(localPath), bytes),
          ),
        );
      }
    }
    return jobs;
  }

  static Future<String?> _readText(File file) async {
    try {
      return await file.readAsString();
    } catch (_) {
      return null;
    }
  }

  static String _missingManifestPath(String root) =>
      p.join(root, 'glyphs', '.missing-urls.txt');

  // Known-404 memo: a fontstack covers only a fraction of the 256 Unicode
  // ranges. Once a URL has 404'd it is recorded here and not asked for again.
  // Keyed by full URL, so a changed glyph server naturally retries.
  Future<Set<String>> _readMissingManifest(String root) async {
    try {
      final file = File(_missingManifestPath(root));
      if (!await file.exists()) return <String>{};
      return (await file.readAsLines())
          .where((line) => line.isNotEmpty)
          .toSet();
    } catch (_) {
      return <String>{};
    }
  }

  Future<void> _appendMissingManifest(String root, Set<String> urls) async {
    if (urls.isEmpty) return;
    try {
      final file = File(_missingManifestPath(root));
      await file.parent.create(recursive: true);
      await file.writeAsString('${urls.join('\n')}\n', mode: FileMode.append);
    } catch (_) {
      // Best-effort — a failed manifest write only costs re-requests later.
    }
  }

  /// Download [job] unless its file already exists on disk or its URL is a
  /// memoized 404. The content goes to a temporary name and is renamed once it
  /// is whole.
  Future<_Outcome> _download(
    Dio api,
    _DownloadJob job,
    CancelToken? token,
    Set<String> missing,
    Set<String> newMisses,
  ) async {
    if (missing.contains(job.url)) return _Outcome.skipped;
    if (await File(job.localPath).exists()) return _Outcome.skipped;
    await Directory(p.dirname(job.localPath)).create(recursive: true);
    final temp = File('${job.localPath}$mapCacheTempSuffix');
    // Dio's receive timeout does not bound a body that stalls, so the file has
    // a token of its own that follows the pass's token, or the shared client's
    // when the pass has none, and is cancelled when the time is up.
    final fileToken = CancelToken();
    final parent = token ?? ref.read(apiProvider.notifier).sessionCancelToken;
    unawaited(parent.whenCancel.then((e) => fileToken.cancel(e.error)));
    final timer = Timer(fileTimeout, () => fileToken.cancel('timeout'));
    try {
      await api.download(job.url, temp.path, cancelToken: fileToken);
      if (job.isComplete(await temp.readAsBytes())) {
        await temp.rename(job.localPath);
        return _Outcome.fetched;
      }
    } catch (e) {
      if (e is DioException && e.response?.statusCode == 404) {
        newMisses.add(job.url);
        return _Outcome.fetched;
      }
    } finally {
      timer.cancel();
    }
    try {
      if (await temp.exists()) await temp.delete();
    } catch (_) {
      // The next session's sweep removes leftovers.
    }
    return _Outcome.failed;
  }

  /// Runs [jobs] with at most [_maxConcurrentDownloads] downloads in flight
  /// until they are done, [token] is cancelled or [_maxFailuresInRow] files
  /// failed in a row. The shared iterator is only advanced synchronously
  /// (between awaits), so no two workers ever claim the same job. Returns the
  /// number of jobs that have a file or a known 404.
  Future<int> _runPooled(
    Dio api,
    List<_DownloadJob> jobs,
    CancelToken? token,
    Set<String> missing,
    Set<String> newMisses,
  ) async {
    final iterator = jobs.iterator;
    var done = 0;
    var failuresInRow = 0;
    Future<void> worker() async {
      while (failuresInRow < _maxFailuresInRow &&
          token?.isCancelled != true &&
          iterator.moveNext()) {
        final outcome = await _download(
          api,
          iterator.current,
          token,
          missing,
          newMisses,
        );
        switch (outcome) {
          case _Outcome.skipped:
            done++;
          case _Outcome.fetched:
            done++;
            failuresInRow = 0;
          case _Outcome.failed:
            failuresInRow++;
        }
      }
    }

    await Future.wait(<Future<void>>[
      for (var i = 0; i < _maxConcurrentDownloads; i++) worker(),
    ]);
    return done;
  }
}

enum _Outcome { skipped, fetched, failed }

/// A single glyph/sprite file to fetch: a remote URL, its on-disk target and
/// the check that its content is whole.
class _DownloadJob {
  const _DownloadJob({
    required this.url,
    required this.localPath,
    required this.isComplete,
  });

  final String url;
  final String localPath;
  final bool Function(Uint8List bytes) isComplete;
}
