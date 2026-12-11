import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show debugPrint, visibleForTesting;
import 'package:maplibre/maplibre.dart' show LngLatBounds;
import 'package:path_provider/path_provider.dart';
import 'package:pmtiles/pmtiles.dart';
import 'package:wanderer/entities/region_entity.dart';
import 'package:wanderer/models/map_style_sources.dart';
import 'package:wanderer/objectbox.g.dart';
import 'package:wanderer/provider/glyph_sprite_cache_provider.dart';
import 'package:wanderer/services/map_source_persistence.dart';
import 'package:wanderer/services/pmtiles_integrity.dart';
import 'package:wanderer/services/tile_proxy_identity.dart';
import 'package:wanderer/services/tile_repository_manager.dart';
import 'package:wanderer/util/geo/xyz_tile_bounds.dart';
import 'package:wanderer/util/region/file_path.dart';
import 'package:wanderer/util/region/map_cache_check.dart';
import 'package:wanderer/util/region/map_cache_path.dart';

/// TileJSON document for the operator's hillshade DEM source. Must stay
/// byte-identical to `hillshadeSource.url` in `assets/map/wanderer_*.json`.
///
/// It is a TileJSON URL, not an XYZ template, so the DEM redirect target must
/// be resolved from its `tiles[0]` — unlike the vector source, whose
/// `/map/style-sources` `tileUrl` is already a template.
const String kDemTileJsonUrl = 'https://tiles.mapterhorn.com/tilejson.json';

/// Loopback-only `HttpServer` serving four route families: vector/DEM tiles
/// from the `.pmtiles` archives of the downloaded regions that overlap the
/// tile (vector tiles up to zoom 6 also from the world archive), and
/// glyphs/sprites from the shared `map_cache`.
///
/// Tiles are never reverse-proxied — their per-pan volume must stay off the
/// root isolate, so a coverage miss answers 302/503 and lets MapLibre fetch
/// from the CDN itself. Glyphs and sprites are, since a style load issues only
/// a handful and write-through caching is what lets a first-run-offline map
/// render labels at all.
///
/// Every composed style bakes in one static XYZ source per kind rather than
/// adding and removing per-region `pmtiles://` sources as the camera moves.
/// That incremental reconcile used to desync its tracking sets under
/// overlapping camera-idle events; here there is nothing left to race, because
/// each request resolves its own regions via [resolveRegionsForTile].
///
/// Binds `InternetAddress.loopbackIPv4` on a port drawn once at install from
/// the IANA dynamic range and persisted (`tile_proxy_identity.dart`) —
/// MapLibre's ambient cache keys on the loopback URL, so a port that changes
/// every launch orphans the tile cache. Unguessability comes from that port
/// being random and from every route requiring a per-install 128-bit secret
/// path segment.
class TileProxyServer {
  final HttpServer _server;
  final String _secret;

  final List<RegionEntity> Function() _readRegions;
  final MapStyleSources? Function() _readStyleSources;
  final String? Function() _readDemTemplate;
  final void Function(String template) _writeDemTemplate;

  /// Where the finished world archive lives. The file does not have to exist.
  final String _worldArchivePath;

  /// Shared glyph/sprite cache root, `<app-docs>/map_cache` — resolved once in
  /// [start] so the proxy and the render path agree on the layout.
  final String _cacheRoot;

  /// In-flight upstream glyph/sprite fetches keyed by local cache path, so a
  /// style load requesting the same range from several layers fetches once.
  final Map<String, Future<List<int>?>> _inFlightAssetFetches = {};
  final _ArchiveCache _archiveCache = _ArchiveCache();

  /// Short-TTL memo of the region table — a full `getAll()` per tile is a
  /// table scan per tile during a pan. Regions change on user actions, so a
  /// few seconds of staleness is imperceptible.
  List<RegionEntity>? _regionCache;
  DateTime? _regionCacheAt;
  static const _regionCacheTtl = Duration(seconds: 5);

  /// Short-TTL memo of the operator's upstream templates. Read per request
  /// rather than injected at construction: the proxy starts before the first
  /// `/map/style-sources` fetch completes, so a first-run-online user's
  /// templates land after the server is already serving.
  String? _vectorTemplate;
  String? _demTemplate;
  DateTime? _templatesAt;
  static const _templateCacheTtl = Duration(seconds: 30);

  /// True while a DEM TileJSON resolve is in flight, so at most one is ever
  /// outstanding. Cleared on every exit path.
  bool _demResolveInFlight = false;

  /// A template that is known is kept for [_templateCacheTtl]; one that is not
  /// known is looked up again on every request, since the style sources can
  /// arrive after the proxy has already answered its first tiles.
  void _refreshTemplatesIfStale() {
    final now = DateTime.now();
    final at = _templatesAt;
    final stale = at == null || now.difference(at) >= _templateCacheTtl;
    if (stale || _vectorTemplate == null) {
      _vectorTemplate = _readStyleSources()?.tileUrl;
    }
    if (stale || _demTemplate == null) {
      _demTemplate = _readDemTemplate();
    }
    if (stale) _templatesAt = now;
  }

  List<RegionEntity> _regions() {
    final now = DateTime.now();
    final cachedAt = _regionCacheAt;
    final cached = _regionCache;
    if (cached != null &&
        cachedAt != null &&
        now.difference(cachedAt) < _regionCacheTtl) {
      return cached;
    }
    final fresh = _readRegions();
    _regionCache = fresh;
    _regionCacheAt = now;
    return fresh;
  }

  TileProxyServer._(
    this._server,
    this._secret,
    this._cacheRoot,
    this._worldArchivePath, {
    required List<RegionEntity> Function() regions,
    required MapStyleSources? Function() styleSources,
    required String? Function() demTemplate,
    required void Function(String template) saveDemTemplate,
  }) : _readRegions = regions,
       _readStyleSources = styleSources,
       _readDemTemplate = demTemplate,
       _writeDemTemplate = saveDemTemplate;

  /// Resolved loopback base URL, e.g.
  /// `http://127.0.0.1:54321/<32-hex-secret>`. Carries the per-install secret
  /// — never log it or surface it in UI.
  String get baseUrl => 'http://127.0.0.1:${_server.port}/$_secret';

  /// Binds and starts serving. Must run after `openStore()` and before the
  /// first composed style is built, since [baseUrl] is baked into that style.
  ///
  /// Binds the persisted port so the ambient cache survives a cold start. If
  /// it is occupied, mints and persists a fresh port (never re-minting the
  /// secret) and retries, up to 4 attempts, then falls back to an OS-assigned
  /// port — which orphans the cache for one launch only.
  static Future<TileProxyServer> start(Store store) async {
    final identity = resolveTileProxyIdentity(store);
    final secret = identity.secret;
    var port = identity.port;
    final cachePaths = await resolveGlyphSpriteCachePaths();

    HttpServer? server;
    const maxBindAttempts = 4;
    for (var attempt = 1; attempt <= maxBindAttempts; attempt++) {
      try {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
        break;
      } catch (e) {
        // Catch every bind failure, not just SocketException: anything else
        // would escape `start()` and crash before `runApp`, skipping the
        // fallback above.
        debugPrint(
          'TileProxyServer: bind attempt $attempt/$maxBindAttempts on port '
          '$port failed — $e',
        );
        if (attempt == maxBindAttempts) break;
        port = mintTileProxyIdentity().port;
        persistTileProxyPort(store, port);
      }
    }

    if (server == null) {
      debugPrint(
        'TileProxyServer: exhausted $maxBindAttempts bind attempts on the '
        'persisted port; falling back to an OS-assigned port. The ambient '
        'tile cache will be orphaned this launch only.',
      );
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    }

    final documents = await getApplicationDocumentsDirectory();
    final proxy = TileProxyServer._(
      server,
      secret,
      cachePaths.root,
      worldArchivePath(documents.path),
      regions: () => store.box<RegionEntity>().getAll(),
      styleSources: () => readPersistedMapStyleSources(store),
      demTemplate: () => readPersistedDemTileTemplate(store),
      saveDemTemplate: (template) =>
          writePersistedDemTileTemplate(store, template),
    );
    proxy._serve();
    return proxy;
  }

  /// Starts a server on an OS-assigned port without a [Store], for tests.
  @visibleForTesting
  static Future<TileProxyServer> startWith({
    required String secret,
    required String cacheRoot,
    required String worldArchivePath,
    required List<RegionEntity> Function() regions,
    required MapStyleSources? Function() styleSources,
    required String? Function() demTemplate,
    void Function(String template)? saveDemTemplate,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final proxy = TileProxyServer._(
      server,
      secret,
      cacheRoot,
      worldArchivePath,
      regions: regions,
      styleSources: styleSources,
      demTemplate: demTemplate,
      saveDemTemplate: saveDemTemplate ?? (_) {},
    );
    proxy._serve();
    return proxy;
  }

  /// Subscribes to the request stream.
  ///
  /// `Stream.listen` with `cancelOnError: false` rather than `await for`,
  /// which terminates on the first stream error and would silently kill the
  /// proxy for the rest of the process lifetime.
  void _serve() {
    _server.listen(
      (request) {
        unawaited(
          _handle(request).catchError((Object _) {
            request.response.statusCode = HttpStatus.internalServerError;
            return request.response.close();
          }),
        );
      },
      onError: (Object e) {
        debugPrint('TileProxyServer: request stream error (continuing) — $e');
      },
      cancelOnError: false,
    );
  }

  /// Closes the server and every cached archive handle. Tests and defensive
  /// shutdown only — production keeps it alive for the process lifetime, since
  /// a loopback bind costs nothing while idle.
  Future<void> stop() async {
    await _archiveCache.closeAll();
    await _server.close(force: true);
  }

  /// Routes four families under `/<secret>/…`: `vector/{z}/{x}/{y}.pbf` and
  /// `dem/{z}/{x}/{y}.png` (every overlapping region archive, smallest first,
  /// for vector tiles up to zoom 6 then the world archive, otherwise
  /// redirect-or-503), plus `glyphs/{fontstack}/{range}.pbf` and
  /// `sprite/<fileName>` (local-first, reverse-proxied with write-through on a
  /// miss).
  ///
  /// 404/400 is reserved for requests that can never succeed: empty path,
  /// wrong secret, unknown route shape, out-of-range z/x/y, or a
  /// non-whitelisted fontstack or filename. Every recoverable miss — uncovered
  /// tile, region with no package path, vanished archive, tile absent from
  /// every archive that could hold it, uncached asset with no known upstream —
  /// goes to [_redirectOrUnavailable] instead.
  Future<void> _handle(HttpRequest request) async {
    final segments = request.uri.pathSegments;
    if (segments.isEmpty) {
      request.response.statusCode = HttpStatus.notFound;
      return request.response.close();
    }
    if (!_constantTimeEquals(segments[0], _secret)) {
      request.response.statusCode = HttpStatus.notFound;
      return request.response.close();
    }

    final kind = segments.length >= 2 ? segments[1] : '';

    if (kind == 'vector' || kind == 'dem') {
      if (segments.length != 5) {
        request.response.statusCode = HttpStatus.notFound;
        return request.response.close();
      }

      final z = int.tryParse(segments[2]);
      final x = int.tryParse(segments[3]);
      final y = int.tryParse(segments[4].split('.').first);

      // Bounds-check before constructing a ZXY — its constructor `assert` is
      // stripped in release builds.
      if (z == null ||
          x == null ||
          y == null ||
          z < 0 ||
          z > 26 ||
          x < 0 ||
          x >= (1 << z) ||
          y < 0 ||
          y >= (1 << z)) {
        request.response.statusCode = HttpStatus.badRequest;
        return request.response.close();
      }

      // Computed once and reused by every recoverable-miss branch below.
      final target = _upstreamRedirectTargetFor(kind, z: z, x: x, y: y);

      final tileId = ZXY(z, x, y).toTileId();

      // The first archive that has the tile answers; an archive that is gone
      // mid-session, damaged or lacks the tile hands over to the next one.
      for (final archivePath in _archivesFor(kind, z, x, y)) {
        final served = await _readTile(archivePath, tileId);
        if (served != null) return _sendTile(request, served);
      }

      // Redirect upstream rather than 404: the tile could still succeed via
      // the CDN.
      return _redirectOrUnavailable(request, target);
    }

    if (kind == 'glyphs') {
      return _handleGlyphRequest(request, segments);
    }
    if (kind == 'sprite') {
      return _handleSpriteRequest(request, segments);
    }

    request.response.statusCode = HttpStatus.notFound;
    return request.response.close();
  }

  /// The archives that may hold tile [z]/[x]/[y] of [kind], in the order they
  /// are asked: every overlapping region, smallest first, then the world
  /// archive for vector tiles up to its top zoom. Evaluated lazily, so an
  /// archive is only opened once the ones before it missed.
  ///
  /// Paths come ONLY from the regions' own `localFilePath`, validated at write
  /// time, and the fixed world path — never from the request path. That is
  /// what eliminates traversal structurally.
  Iterable<String> _archivesFor(String kind, int z, int x, int y) sync* {
    final dem = kind == 'dem';
    final bounds = tileToBounds(z, x, y);
    // resolveRegionsForTile is @visibleForTesting so its pure shape stays
    // testable without a live Store; this is its one production caller.
    // ignore: invalid_use_of_visible_for_testing_member
    final regions = resolveRegionsForTile(
      _regions(),
      LngLatBounds(
        longitudeWest: bounds.west,
        longitudeEast: bounds.east,
        latitudeSouth: bounds.south,
        latitudeNorth: bounds.north,
      ),
      dem: dem,
    );
    for (final region in regions) {
      final path = dem
          ? region.demPackage.target?.localFilePath
          : region.vectorPackage.target?.localFilePath;
      if (path != null) yield path;
    }
    if (!dem && z <= worldArchiveMaxZoom) yield _worldArchivePath;
  }

  /// Reads one tile from the archive at [archivePath], decompressed. `null`
  /// when the file or the tile is missing, the file is damaged or the read
  /// fails.
  ///
  /// The file is checked on every call, so an archive that finished
  /// downloading or was replaced mid-session is served from the next request
  /// on. A tile that is stored in full but has no content is a valid tile and
  /// is returned with empty bytes; a tile cut short is a miss.
  Future<({List<int> bytes, String mimeType})?> _readTile(
    String archivePath,
    int tileId,
  ) async {
    try {
      final archive = await _archiveCache.forPath(archivePath);
      if (archive == null) return null;
      final entry = await archive.lookup(tileId);
      if (entry == null) return null;
      final tile = await archive.tile(tileId);
      if (tile.compressedBytes().length != entry.length) return null;
      return (bytes: tile.bytes(), mimeType: tile.type.mimeType());
    } catch (_) {
      return null;
    }
  }

  Future<void> _sendTile(
    HttpRequest request,
    ({List<int> bytes, String mimeType}) tile,
  ) {
    // Decompressed bytes with no Content-Encoding header — safer than
    // serving compressed bytes plus the header.
    request.response.headers.contentType = ContentType.parse(tile.mimeType);
    // Without Cache-Control MapLibre treats every tile as immediately
    // expired and re-runs the whole resolve + pmtiles read per pan revisit.
    // One day balances that against a re-downloaded region's updated tiles
    // (same URLs) becoming visible.
    request.response.headers.set(
      HttpHeaders.cacheControlHeader,
      'public, max-age=86400',
    );
    request.response.add(tile.bytes);
    return request.response.close();
  }

  /// Handles `/<secret>/glyphs/{fontstack}/{range}.pbf`.
  ///
  /// A non-whitelisted fontstack or malformed range 404s without touching the
  /// filesystem. A whitelisted request is served local-first, falling back to
  /// a write-through-cached fetch of the operator's `glyphUrl`.
  Future<void> _handleGlyphRequest(
    HttpRequest request,
    List<String> segments,
  ) async {
    if (segments.length != 4) {
      request.response.statusCode = HttpStatus.notFound;
      return request.response.close();
    }
    final fontstack = segments[2];
    final range = segments[3].split('.').first;

    String localPath;
    try {
      localPath = glyphCacheFilePath(_cacheRoot, fontstack, range);
    } on ArgumentError {
      request.response.statusCode = HttpStatus.notFound;
      return request.response.close();
    }

    // {fontstack} carries spaces — encode only for the remote URL; the
    // on-disk directory keeps the literal name.
    final sources = _readStyleSources();
    final upstreamUrl = sources?.glyphUrl
        .replaceAll('{fontstack}', Uri.encodeComponent(fontstack))
        .replaceAll('{range}', range);

    return _serveCachedAsset(
      request,
      localPath: localPath,
      upstreamUrl: upstreamUrl,
      contentType: ContentType('application', 'x-protobuf'),
    );
  }

  /// Handles `/<secret>/sprite/<fileName>`.
  ///
  /// A non-whitelisted filename 404s without touching the filesystem.
  /// `spriteUrl` is a theme-agnostic base and the whitelisted filename already
  /// carries its `light`/`dark` variant, so no variant is appended.
  Future<void> _handleSpriteRequest(
    HttpRequest request,
    List<String> segments,
  ) async {
    if (segments.length != 3) {
      request.response.statusCode = HttpStatus.notFound;
      return request.response.close();
    }
    final fileName = segments[2];

    String localPath;
    try {
      localPath = spriteCacheFilePath(_cacheRoot, fileName);
    } on ArgumentError {
      request.response.statusCode = HttpStatus.notFound;
      return request.response.close();
    }

    final sources = _readStyleSources();
    final upstreamUrl = sources == null
        ? null
        : '${sources.spriteUrl}/$fileName';

    final contentType = fileName.endsWith('.png')
        ? ContentType('image', 'png')
        : ContentType('application', 'json');

    return _serveCachedAsset(
      request,
      localPath: localPath,
      upstreamUrl: upstreamUrl,
      contentType: contentType,
    );
  }

  /// Serves a glyph/sprite local-first, falling back to a write-through-cached
  /// upstream fetch — the one place this proxy fetches bytes itself.
  ///
  /// 1. Serve [localPath] if it exists.
  /// 2. If [upstreamUrl] is null or unsafe, answer 503, never 404: the
  ///    template may simply not have been fetched yet.
  /// 3. Otherwise fetch it (deduplicated per [localPath]), write through via
  ///    `<localPath>.part` + [File.rename], and serve. Any failure deletes the
  ///    partial file and answers 503.
  Future<void> _serveCachedAsset(
    HttpRequest request, {
    required String localPath,
    required String? upstreamUrl,
    required ContentType contentType,
  }) async {
    final cached = File(localPath);
    if (await cached.exists()) {
      final bytes = await cached.readAsBytes();
      request.response.headers.contentType = contentType;
      request.response.headers.set(
        HttpHeaders.cacheControlHeader,
        'public, max-age=86400',
      );
      request.response.add(bytes);
      return request.response.close();
    }

    final upstreamUri = upstreamUrl == null
        ? null
        : Uri.tryParse(upstreamUrl);
    if (upstreamUri == null || !isSafeRedirectTarget(upstreamUri)) {
      return _redirectOrUnavailable(request, null);
    }

    final bytes = await _fetchAndCacheAsset(localPath, upstreamUrl!);
    if (bytes == null) {
      return _redirectOrUnavailable(request, null);
    }

    request.response.headers.contentType = contentType;
    request.response.headers.set(
      HttpHeaders.cacheControlHeader,
      'public, max-age=86400',
    );
    request.response.add(bytes);
    return request.response.close();
  }

  /// Fetches [upstreamUrl] into [localPath], deduplicated so concurrent
  /// requests for the same asset produce one fetch. `null` on failure.
  Future<List<int>?> _fetchAndCacheAsset(String localPath, String upstreamUrl) {
    final inFlight = _inFlightAssetFetches[localPath];
    if (inFlight != null) return inFlight;
    final future = _downloadAndWriteThrough(localPath, upstreamUrl);
    _inFlightAssetFetches[localPath] = future;
    unawaited(
      future.whenComplete(() => _inFlightAssetFetches.remove(localPath)),
    );
    return future;
  }

  /// Downloads [upstreamUrl] and writes it through atomically — to
  /// `<localPath>.part`, then [File.rename]d — so a truncated file is never
  /// left where a later local-first read would serve it as complete. Content
  /// that is not a whole glyph or sprite file, such as the login page of a
  /// public Wi-Fi, is neither stored nor served.
  Future<List<int>?> _downloadAndWriteThrough(
    String localPath,
    String upstreamUrl,
  ) async {
    final partialPath = '$localPath.part';
    final client = HttpClient();
    try {
      final httpRequest = await client.getUrl(Uri.parse(upstreamUrl));
      final response = await httpRequest.close();
      if (response.statusCode != HttpStatus.ok) {
        return null;
      }
      final builder = BytesBuilder();
      await for (final chunk in response) {
        builder.add(chunk);
      }
      final bytes = builder.takeBytes();
      final whole = localPath.endsWith('.pbf')
          ? isCompleteGlyphFile(bytes)
          : isCompleteSpriteFile(localPath, bytes);
      if (!whole) return null;
      final file = File(localPath);
      await file.parent.create(recursive: true);
      final partialFile = File(partialPath);
      await partialFile.writeAsBytes(bytes);
      await partialFile.rename(localPath);
      return bytes;
    } catch (e) {
      debugPrint('TileProxyServer: asset fetch failed for $upstreamUrl: $e');
      final partialFile = File(partialPath);
      if (await partialFile.exists()) {
        await partialFile.delete();
      }
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Resolves this request's upstream redirect target from the persisted
  /// templates, refreshing the TTL memo first.
  ///
  /// A DEM request with no known template kicks off a one-shot background
  /// resolve and answers `null` (503) immediately; the tile that got the 503
  /// stays stretched from its parent until it is needed anew, and later
  /// requests find the template. The vector template needs no such step —
  /// `tileUrl` is already an XYZ template.
  String? _upstreamRedirectTargetFor(
    String kind, {
    required int z,
    required int x,
    required int y,
  }) {
    _refreshTemplatesIfStale();
    if (kind == 'dem') {
      if (_demTemplate == null && !_demResolveInFlight) {
        _demResolveInFlight = true;
        unawaited(_resolveDemTemplate());
      }
      return buildUpstreamRedirect(_demTemplate, z: z, x: x, y: y);
    }
    return buildUpstreamRedirect(_vectorTemplate, z: z, x: x, y: y);
  }

  /// One-shot resolution of the DEM XYZ template from [kDemTileJsonUrl].
  ///
  /// Uses a plain `dart:io` client, not Dio: the proxy runs before
  /// `ProviderScope` and must not depend on the authenticated API client.
  ///
  /// Every failure — non-2xx, malformed JSON, missing `tiles`, or a candidate
  /// [buildUpstreamRedirect] rejects — is swallowed with a `debugPrint`. DEM
  /// requests keep answering 503 until a later attempt succeeds. Only a
  /// validated candidate is persisted.
  Future<void> _resolveDemTemplate() async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse(kDemTileJsonUrl));
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        debugPrint(
          'TileProxyServer: DEM TileJSON fetch returned '
          '${response.statusCode}',
        );
        return;
      }
      final body = await response.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return;
      final tiles = decoded['tiles'];
      if (tiles is! List || tiles.isEmpty) return;
      final candidate = tiles[0];
      if (candidate is! String || candidate.isEmpty) return;
      if (buildUpstreamRedirect(candidate, z: 0, x: 0, y: 0) == null) return;
      _demTemplate = candidate;
      _writeDemTemplate(candidate);
    } catch (e) {
      debugPrint('TileProxyServer: DEM TileJSON resolve failed: $e');
    } finally {
      client.close(force: true);
      _demResolveInFlight = false;
    }
  }

  /// Answers a recoverable miss: 302 to [target] when one is known, 503 when
  /// not.
  ///
  /// The choice is load-bearing. After a 503 MapLibre shows the stretched
  /// parent tile and asks again only when the tile is needed anew; 404 and 204
  /// count as a valid empty tile and are kept as such. Never answer a tile
  /// that might exist elsewhere with either.
  Future<void> _redirectOrUnavailable(HttpRequest request, String? target) {
    if (target != null) {
      request.response.statusCode = HttpStatus.found;
      request.response.headers.set(HttpHeaders.locationHeader, target);
      return request.response.close();
    }
    request.response.statusCode = HttpStatus.serviceUnavailable;
    return request.response.close();
  }
}

/// Whether [uri] is safe as a redirect `Location`: absolute `http`/`https`,
/// non-empty host, not `localhost` or a loopback/link-local address.
///
/// Rejecting local targets prevents the proxy redirecting into itself — an
/// infinite loop that would exhaust OkHttp's 20-hop limit — and stops a
/// tampered or stale template turning it into a relay to another local
/// listener.
@visibleForTesting
bool isSafeRedirectTarget(Uri uri) {
  if (!uri.hasScheme || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return false;
  }
  if (uri.host.isEmpty || uri.host == 'localhost') return false;
  final address = InternetAddress.tryParse(uri.host);
  if (address != null) {
    // `0.0.0.0` / `::` are the unspecified addresses: neither loopback nor
    // link-local, so the checks below miss them, yet they resolve to
    // localhost — the same local relay this guard exists to prevent.
    if (address == InternetAddress.anyIPv4 ||
        address == InternetAddress.anyIPv6) {
      return false;
    }
    if (address.isLoopback || address.isLinkLocal) return false;
  }
  return true;
}

/// Substitutes `{z}`/`{x}`/`{y}` into [template] and validates the result,
/// returning `null` if the template is empty, missing a token, unparseable
/// once substituted, or rejected by [isSafeRedirectTarget].
///
/// Validation runs against the substituted URI, so a host that is only
/// malformed once tokens are filled is still caught. The vector template
/// legitimately carries a `?key=` query string; substitution leaves it alone.
@visibleForTesting
String? buildUpstreamRedirect(
  String? template, {
  required int z,
  required int x,
  required int y,
}) {
  if (template == null || template.isEmpty) return null;
  if (!template.contains('{z}') ||
      !template.contains('{x}') ||
      !template.contains('{y}')) {
    return null;
  }
  final substituted = template
      .replaceAll('{z}', '$z')
      .replaceAll('{x}', '$x')
      .replaceAll('{y}', '$y');
  final uri = Uri.tryParse(substituted);
  if (uri == null) return null;
  if (!isSafeRedirectTarget(uri)) return null;
  return substituted;
}

/// Constant-time equality for the request's secret path segment. Compares
/// lengths once, then XOR-accumulates every code unit with no early exit — an
/// early return would let a co-resident process time-oracle the secret one
/// character at a time.
bool _constantTimeEquals(String a, String b) {
  if (a.length != b.length) return false;
  var accumulator = 0;
  for (var i = 0; i < a.length; i++) {
    accumulator |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return accumulator == 0;
}

/// An archive at a path as it was found: the file's size and modification time
/// then, and the archive, or `null` when the file was rejected.
typedef _CachedArchive = ({
  int size,
  DateTime modified,
  PmTilesArchive? archive,
});

/// Bounded LRU cache of [PmTilesArchive] handles keyed by absolute path — each
/// open re-reads the archive header and root directory, so never reopen per
/// request. Capped so many distinct regions in one session cannot leave an
/// ever-growing set of handles.
///
/// An entry is only used while the file still has the size and modification
/// time it had when it was opened; a file that was replaced is opened anew. A
/// file that could not be opened, or whose sections reach beyond its end, is
/// remembered as rejected until it changes, so it is not read again for every
/// tile. A vanished file is a miss.
class _ArchiveCache {
  static const int _capacity = 8;

  /// Insertion-ordered, doubling as the LRU recency list: [forPath] re-inserts
  /// on every hit, so `_open.keys.first` is the least-recently-used entry.
  final Map<String, _CachedArchive> _open = {};

  /// Opens currently in flight, keyed by path and the file state they started
  /// from.
  ///
  /// Without this, two concurrent requests for the same uncached path both
  /// miss and both open the file. MapLibre bursts tile requests when the camera
  /// enters a region, so that race is the normal case.
  final Map<(String, int, DateTime), Future<PmTilesArchive?>> _opening = {};

  /// Returns the archive at [path], opening (and caching) it if not already
  /// cached. Returns `null` when [path] no longer exists on disk or was
  /// rejected.
  Future<PmTilesArchive?> forPath(String path) async {
    final FileStat stat;
    try {
      stat = await File(path).stat();
    } catch (_) {
      _open.remove(path);
      return null;
    }
    if (stat.type != FileSystemEntityType.file) {
      _open.remove(path);
      return null;
    }

    // Hit: remove + re-insert to move this entry to most-recently-used.
    final cached = _open.remove(path);
    if (cached != null &&
        cached.size == stat.size &&
        cached.modified == stat.modified) {
      _open[path] = cached;
      return cached.archive;
    }

    final key = (path, stat.size, stat.modified);
    final inFlight = _opening[key];
    if (inFlight != null) return inFlight;

    final future = _openAndCache(path, stat);
    _opening[key] = future;
    return future;
  }

  /// Opens [path] and installs the outcome in [_open], evicting down to
  /// [_capacity] first. Always clears its own [_opening] entry.
  Future<PmTilesArchive?> _openAndCache(String path, FileStat stat) async {
    try {
      PmTilesArchive? archive;
      try {
        archive = await PmTilesArchive.fromFile(File(path));
        if (!sectionsFitInFile(archive, stat.size)) archive = null;
      } catch (_) {
        archive = null;
      }

      // An evicted archive is not closed: another request may be reading from
      // it, and a handle holds no open file.
      _open.remove(path);
      while (_open.length >= _capacity) {
        _open.remove(_open.keys.first);
      }
      _open[path] = (
        size: stat.size,
        modified: stat.modified,
        archive: archive,
      );
      return archive;
    } finally {
      _opening.remove((path, stat.size, stat.modified));
    }
  }

  Future<void> closeAll() async {
    for (final cached in _open.values) {
      await cached.archive?.close();
    }
    _open.clear();
  }
}
