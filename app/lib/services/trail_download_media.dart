part of 'trail_download_service.dart';

class _PhotoLocation {
  _PhotoLocation(
    this.record,
    this.urls,
    this.dir,
    this.previousPaths, {
    this.previousUrls = const [],
    this.legacyNames = const {},
  });

  final RecordFunctions record;
  final List<String> urls;
  final String dir;
  final List<String> previousPaths;
  final List<String> previousUrls;
  final Set<String> legacyNames;
  List<String?> slots = [];
  List<String> get saved => slots.whereType<String>().toList();
  bool hasPhotoFailure = false;
  bool hasMissingPhoto = false;
  final listedKeys = <String>{};
  final representedKeys = <String>{};
  final representedOlderNames = <String>{};
}

/// Only explicit, still-referenced paths in an entity's own cache directory
/// can be reused or reclaimed. The old names hashed the complete download
/// URL. New names carry a stable media key plus a unique content slot so that
/// producing a new snapshot never writes over the currently referenced bytes.
class _OfflineMedia {
  _OfflineMedia(
    this.documents,
    this.scope,
    this.api,
    this.check,
    this.newFiles,
  );

  final String documents;
  final _DownloadScope scope;
  final Dio api;
  final void Function() check;
  final Set<String> newFiles;
  int kept = 0;
  int unavailable = 0;

  static const _pointsPerPhoto = 1000;
  static final _cachedName = RegExp(
    r'^(?:[a-f0-9]{24}|cache-[a-f0-9]{24}-local-\d+-\d+)(?:\.[a-zA-Z0-9]{1,10})?$',
  );
  static final _managedKey = RegExp(
    r'^cache-([a-f0-9]{24})-local-\d+-\d+(?:\.[a-zA-Z0-9]{1,10})?$',
  );
  static final _legacyName = RegExp(
    r'^[A-Za-z0-9_-][A-Za-z0-9_.-]*\.[a-zA-Z0-9]+$',
  );

  static Set<String> waypointLegacyNames(WaypointEntity? waypoint) =>
      (waypoint?.photos ?? const <String>[])
          .where(_legacyName.hasMatch)
          .toSet();

  String storedPath(String path) => storePhotoPath(documents, path);

  String? visiblePath(String stored) {
    try {
      return resolvePhotoPath(documents, stored);
    } on ArgumentError {
      return null;
    }
  }

  String? exactStoredPath(String stored) {
    if (p.normalize(stored) != stored) return null;
    return p.isAbsolute(stored) ? stored : p.join(documents, stored);
  }

  String? exactCachePath(String directory, String stored) {
    final path = exactStoredPath(stored);
    return path != null && p.dirname(path) == directory ? path : null;
  }

  bool isFileInOwnedDirectory(String path) {
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.file) {
      return false;
    }
    try {
      checkDirectory(p.dirname(path), create: false);
      return true;
    } on FileSystemException {
      return false;
    }
  }

  String? knownCachePath(
    String directory,
    String stored,
    Set<String> legacyNames,
  ) {
    final exact = exactCachePath(directory, stored);
    final path = exact ?? visiblePath(stored);
    if (path == null || p.dirname(path) != directory) return null;
    final basename = p.basename(path);
    // Before URL-hashed names, the downloader used the server filename.
    // Recognize those only from this waypoint's prior server refs, never by
    // guessing from an arbitrary basename or a path in a different root.
    // Keep the existing portable reader for managed paths, but only exact
    // current-root paths can be newly classified as legacy names or pruned.
    return _cachedName.hasMatch(basename) ||
            (exact != null && legacyNames.contains(basename))
        ? path
        : null;
  }

  Iterable<String> retiredPaths(_PhotoLocation location) sync* {
    final saved = location.saved.toSet();
    for (final stored in location.previousPaths) {
      final visible = visiblePath(stored);
      if (visible != null && saved.contains(visible)) continue;
      final exact = exactCachePath(location.dir, stored);
      final known = knownCachePath(location.dir, stored, location.legacyNames);
      if (!location.hasPhotoFailure) {
        if (exact != null && exact == known) yield exact;
        continue;
      }

      final name = known == null ? null : p.basename(known);
      final key = name == null ? null : _managedKey.firstMatch(name)?.group(1);
      if (key != null &&
          (location.representedKeys.contains(key) ||
              (!location.hasMissingPhoto &&
                  !location.listedKeys.contains(key)))) {
        // A represented key can retire a superseded slot even on a partial
        // refresh. An unlisted key is not proof of removal while a photo
        // is missing: its identity may have changed from inline file to asset.
        if (exact != null && exact == known) yield exact;
      } else if (location.representedOlderNames.contains(name)) {
        // An older alias is redundant only when the same photo was saved
        // and this is the exact previously referenced cache path.
        if (key == null && exact != null && exact == known) yield exact;
      } else if (location.hasMissingPhoto &&
          visible != null &&
          FileSystemEntity.typeSync(visible, followLinks: false) !=
              FileSystemEntityType.notFound) {
        // Keeping the bytes is not enough if dropping the reference hides
        // the old copy. Leave the offline snapshot unchanged.
        throw TrailDownloadFailure.photoCopiesUncertain;
      }
    }
  }

  // Reject symlinks within library/ before opening a file or pruning it.
  // The system-provided documents root itself may be an alias on iOS.
  void checkDirectory(String directory, {required bool create}) {
    var parent = documents;
    for (final segment in p.split(p.relative(directory, from: documents))) {
      parent = p.join(parent, segment);
      final kind = FileSystemEntity.typeSync(parent, followLinks: false);
      if (kind == FileSystemEntityType.directory) continue;
      if (create && kind == FileSystemEntityType.notFound) {
        Directory(parent).createSync();
      } else {
        throw FileSystemException(
          'Offline photo directory unavailable',
          parent,
        );
      }
    }
  }

  Future<void> download(
    List<_PhotoLocation> locations,
    void Function(int, int)? onProgress, {
    required bool allowCachedCopies,
  }) async {
    final total =
        locations.fold(0, (sum, loc) => sum + loc.urls.length) *
        _pointsPerPhoto;
    var done = 0;
    void onDelta(int delta) {
      done += delta;
      onProgress?.call(done, total);
    }

    // Future.wait preserves list order despite completion order and waits for
    // every in-flight file before an abort can clean up its new files.
    await Future.wait(
      locations.where((location) => location.urls.isNotEmpty).map((
        location,
      ) async {
        check();
        checkDirectory(location.dir, create: true);
        final previous = allowCachedCopies
            ? location.previousPaths
                  .map(
                    (path) => knownCachePath(
                      location.dir,
                      path,
                      location.legacyNames,
                    ),
                  )
                  .whereType<String>()
                  .toList()
            : const <String>[];
        final oldUrls = _parsePrevious(location, location.previousUrls);
        location.slots = await Future.wait(
          location.urls.map(
            (raw) => _download(location, raw, previous, oldUrls, onDelta),
          ),
        );
      }),
    );
  }

  List<_PhotoAddress> _parsePrevious(
    _PhotoLocation location,
    List<String> urls,
  ) => urls
      .map((url) => _PhotoAddress.parse(scope.base, location.record, url))
      .whereType<_PhotoAddress>()
      .toList();

  Set<String> _olderNames(
    _PhotoAddress photo,
    List<_PhotoAddress> previous,
    Set<String> legacyNames,
  ) => {
    ...photo.oldNames,
    for (final old in previous)
      if (old.key == photo.key) ...old.oldNames,
    if (legacyNames.contains(photo.legacyFilename)) photo.legacyFilename!,
  };

  String? _cachedCopy(
    _PhotoAddress photo,
    Set<String> aliases,
    Iterable<String> previous,
  ) {
    for (final path in previous) {
      final name = p.basename(path);
      if ((_managedKey.firstMatch(name)?.group(1) == photo.key ||
              aliases.contains(name)) &&
          FileSystemEntity.typeSync(path, followLinks: false) ==
              FileSystemEntityType.file &&
          File(path).lengthSync() > 0) {
        return path;
      }
    }
    return null;
  }

  /// Called only after the transaction verifies the former waypoint identity
  /// and library membership. A detached row supplies fallback candidates,
  /// never new inventory or pruning candidates.
  void keepDetachedCopies(
    _PhotoLocation location,
    Iterable<String> storedPaths,
    List<String> previousUrls,
    Set<String> legacyNames,
  ) {
    if (!location.hasMissingPhoto) return;
    final previous = storedPaths
        .map((stored) => exactCachePath(location.dir, stored))
        .whereType<String>()
        .where(
          (path) => knownCachePath(location.dir, path, legacyNames) == path,
        )
        .where(isFileInOwnedDirectory)
        .toList();
    final oldUrls = _parsePrevious(location, previousUrls);
    for (final (index, raw) in location.urls.indexed) {
      if (location.slots[index] != null) continue;
      final photo = _PhotoAddress.parse(scope.base, location.record, raw);
      if (photo == null) continue;
      final path = _cachedCopy(
        photo,
        _olderNames(photo, oldUrls, legacyNames),
        previous,
      );
      if (path == null) continue;
      location.slots[index] = path;
      kept++;
      unavailable--;
    }
  }

  Future<String?> _download(
    _PhotoLocation location,
    String raw,
    List<String> previous,
    List<_PhotoAddress> oldUrls,
    void Function(int) onDelta,
  ) async {
    var reported = 0;
    void report(double fraction) {
      final points = (fraction.clamp(0.0, 1.0) * _pointsPerPhoto).round();
      if (points <= reported) return;
      onDelta(points - reported);
      reported = points;
    }

    final photo = _PhotoAddress.parse(scope.base, location.record, raw);
    try {
      check();
      if (photo != null) {
        location.listedKeys.add(photo.key);
        final aliases = _olderNames(photo, oldUrls, location.legacyNames);
        void represented() {
          location.representedKeys.add(photo.key);
          location.representedOlderNames.addAll(aliases);
        }

        final finalPath = p.join(
          location.dir,
          'cache-${photo.key}-${mintLocalId()}${photo.suffix}',
        );
        try {
          await _downloadTracked(photo.uri, finalPath, report);
          represented();
          return finalPath;
        } on DioException catch (error) {
          check();
          final cause = error.error;
          if (cause is FileSystemException) throw cause;
          if (CancelToken.isCancel(error)) rethrow;
        } on FormatException {
          // Invalid/incomplete media is a per-photo failure, not a listing
          // failure. It may still have a known, authorized cached copy.
          check();
        }
        location.hasPhotoFailure = true;
        final path = _cachedCopy(photo, aliases, previous);
        if (path != null) {
          kept++;
          represented();
          return path;
        }
      } else {
        location.hasPhotoFailure = true;
      }
      unavailable++;
      location.hasMissingPhoto = true;
      return null;
    } finally {
      report(1);
    }
  }

  Future<void> _downloadTracked(
    Uri uri,
    String destination,
    void Function(double) report,
  ) async {
    var sawRealProgress = false;
    final start = DateTime.now();
    final timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (sawRealProgress) return;
      final elapsed = DateTime.now().difference(start).inMilliseconds;
      report((elapsed / 5000).clamp(0.0, 0.9));
    });
    final temporary = File('$destination.part');
    try {
      for (var redirects = 0; ; redirects++) {
        if (!_webUri(uri)) throw const FormatException('Invalid photo URL');
        final headers = <String, String>{};
        final jar = WandererImageCacheManager.cookieJar;
        if (jar != null &&
            uri.host == WandererImageCacheManager.serverHost &&
            uri.origin == Uri.parse(scope.base).origin) {
          final cookies = (await jar.loadForRequest(uri))
              .where((cookie) => !cookie.secure || uri.isScheme('https'))
              .toList();
          if (cookies.isNotEmpty) {
            headers['cookie'] = CookieManager.getCookies(cookies);
          }
        }
        check();
        final response = await api.download(
          uri.toString(),
          temporary.path,
          cancelToken: scope.token,
          options: Options(
            headers: headers,
            followRedirects: false,
            validateStatus: (status) =>
                status != null && status >= 200 && status < 400,
          ),
          onReceiveProgress: (received, total) {
            if (total <= 0) return;
            sawRealProgress = true;
            // Reaching the byte count is not yet a committed staged file.
            report((received / total).clamp(0.0, 0.99));
          },
        );
        check();
        final location = response.headers.value('location');
        if (const [301, 302, 303, 307, 308].contains(response.statusCode) &&
            location != null) {
          if (redirects >= 5)
            throw const FormatException('Too many photo redirects');
          uri = uri.resolve(location);
          continue;
        }
        final mime = response.headers
            .value(Headers.contentTypeHeader)
            ?.toLowerCase();
        if (response.statusCode != 200 ||
            (mime?.startsWith('text/html') ?? false) ||
            (mime?.startsWith('application/json') ?? false) ||
            await temporary.length() == 0) {
          throw const FormatException('No photo data received');
        }
        break;
      }
      check();
      checkDirectory(p.dirname(destination), create: false);
      if (FileSystemEntity.typeSync(destination, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw FileSystemException(
          'Offline photo slot already exists',
          destination,
        );
      }
      // No old photo is overwritten; only this operation knows the new path.
      // Register synchronously, before any later operation can throw.
      temporary.renameSync(destination);
      newFiles.add(destination);
    } finally {
      timer.cancel();
      _deleteFileBestEffort(temporary.path);
    }
  }
}

bool _webUri(Uri uri) =>
    (uri.isScheme('https') || uri.isScheme('http')) &&
    uri.host.isNotEmpty &&
    uri.userInfo.isEmpty;

String _hashPhotoKey(String key) =>
    sha256.convert(utf8.encode(key)).toString().substring(0, 24);

class _PhotoAddress {
  _PhotoAddress(
    this.uri,
    this.key,
    this.suffix,
    this.oldNames,
    this.legacyFilename,
  );

  final Uri uri;
  final String key;
  final String suffix;
  final Set<String> oldNames;
  final String? legacyFilename;

  static String _suffix(Uri uri) {
    final extension = p.extension(fileNameSegment(uri.pathSegments.last));
    return RegExp(r'^\.[a-zA-Z0-9]{1,10}$').hasMatch(extension)
        ? extension
        : '';
  }

  static _PhotoAddress? parse(String base, RecordFunctions record, String raw) {
    if (raw.trim().isEmpty || raw == '.' || raw == '..') return null;
    try {
      final root = base.endsWith('/api/v1')
          ? base.substring(0, base.length - 7)
          : base;
      final resolved = Uri.parse(record.getFileUrl(root, raw)!);
      if (!_webUri(resolved) || resolved.pathSegments.isEmpty) return null;
      final uri = resolved.removeFragment();
      final suffix = _suffix(uri);
      var identity = 'url:$uri';
      String? legacyFilename;
      final aliases = {resolved, uri};
      final instance = Uri.parse(base);
      if (uri.origin == instance.origin) {
        // The two current asset file routes address the same stable asset
        // id. Bearer/share query changes don't change that id. Arbitrary
        // URLs can't make this claim and match only their exact address.
        final parts = uri.pathSegments;
        final prefix = instance.pathSegments;
        final tail = listEquals(parts.take(prefix.length).toList(), prefix)
            ? parts.skip(prefix.length).toList()
            : parts.length >= 2 && parts[0] == 'api' && parts[1] == 'v1'
            ? parts.skip(2).toList()
            : const <String>[];
        String? asset;
        const assets = {'assetcollect001', 'assets'};
        if (tail.length == 3 && tail[0] == 'assets' && tail[2] == 'file') {
          asset = recordIdDirSegment(tail[1]);
        } else if (tail.length == 4 &&
            tail[0] == 'files' &&
            assets.contains(tail[1])) {
          asset = recordIdDirSegment(tail[2]);
        }
        if (asset != null) {
          identity = '$base:asset:$asset';
          aliases.add(Uri.parse('${uri.origin}${uri.path}'));
          aliases.add(Uri.parse('$base/assets/$asset/file'));
          aliases.add(Uri.parse('${uri.origin}/api/v1/assets/$asset/file'));
        } else if (tail.length == 4 &&
            tail[0] == 'files' &&
            tail[1] == record.collectionId &&
            tail[2] == record.id) {
          identity =
              '$base:file:${record.collectionId}:${record.id}:${tail[3]}';
          legacyFilename = tail[3];
          aliases.add(Uri.parse('${uri.origin}${uri.path}'));
        }
      }
      return _PhotoAddress(uri, _hashPhotoKey(identity), suffix, {
        for (final alias in aliases)
          '${_hashPhotoKey(alias.toString())}${_suffix(alias)}',
      }, legacyFilename);
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
  }
}

void _deleteFileBestEffort(String path) {
  try {
    if (FileSystemEntity.typeSync(path, followLinks: false) ==
        FileSystemEntityType.file) {
      File(path).deleteSync();
    }
  } on FileSystemException catch (error) {
    debugPrint('Unable to remove unused offline photo: $error');
  }
}
