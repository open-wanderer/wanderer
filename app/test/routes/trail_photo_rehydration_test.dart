// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart' hide ProgressCallback;
import 'package:dio/io.dart';
import 'package:flutter/material.dart';
import 'package:flutter_form_builder/flutter_form_builder.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:form_builder_validators/form_builder_validators.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';
import 'package:wanderer/components/base/wanderer_photo.dart';
import 'package:wanderer/components/base/wanderer_photo_picker.dart';
import 'package:wanderer/components/trail/waypoint_card.dart';
import 'package:wanderer/entities/settings_entity.dart';
import 'package:wanderer/entities/trail_entity.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/entities/waypoint_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/settings.dart';
import 'package:wanderer/models/tag.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/models/waypoint.dart';
import 'package:wanderer/objectbox.g.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/map_style_json_provider.dart';
import 'package:wanderer/provider/objectbox_store_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/provider/trail/trail_sync_provider.dart';
import 'package:wanderer/routes/trail_create_screen.dart';
import 'package:wanderer/services/asset_photo_client.dart';
import 'package:wanderer/services/photo_mutation_service.dart';
import 'package:wanderer/store/app_photo_paths.dart';
import 'package:wanderer/store/local_photo_store.dart';
import 'package:wanderer/store/local_trail_store.dart';
import 'package:wanderer/util/gpx/conversion.dart';
import 'package:wanderer/util/image_cache.dart';

part 'trail_capture_save_scenarios.dart';
part 'trail_capture_review_scenarios.dart';

const _actor = 'actor0000000001';
const _target = PhotoTarget.trail('trail0000000001');

class _Paths extends PathProviderPlatform {
  _Paths(this.path, {this.cache});
  final String path;
  final String? cache;
  Future<void> Function()? beforeDocuments;
  @override
  Future<String> getApplicationDocumentsPath() async {
    await beforeDocuments?.call();
    return path;
  }

  @override
  Future<String> getTemporaryPath() async => cache ?? path;
  @override
  Future<String> getApplicationSupportPath() async => path;
}

class _Api extends Api {
  _Api(this.client);
  final Dio client;
  @override
  Dio build() => client;
}

class _Auth extends Auth {
  _Auth([this.serverUrl = 'https://a.example']);
  final String serverUrl;

  @override
  UserEntity? build() => UserEntity(
    id: 'user00000000001',
    collectionId: 'users',
    collectionName: 'users',
    actorId: _actor,
    username: 'hiker',
    preferredUsername: 'hiker',
    email: 'hiker@a.example',
    iri: 'https://a.example/hiker',
    serverUrl: serverUrl,
    created: DateTime(2026),
    updated: DateTime(2026),
  );
}

// The photo flow uses the real form and router. Supply the rich text engine's
// ready/command protocol through a headless WebView, keeping its form pristine.
class _HeadlessWebView extends WebViewPlatform {
  VoidCallback? onReady;

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => _Controller(params, onReady);
  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => _Navigation(params);
  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _WebView(params);
}

class _Navigation extends PlatformNavigationDelegate {
  _Navigation(super.params) : super.implementation();
  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback callback,
  ) async {}
  @override
  Future<void> setOnPageStarted(PageEventCallback callback) async {}
  @override
  Future<void> setOnPageFinished(PageEventCallback callback) async {}
  @override
  Future<void> setOnProgress(ProgressCallback callback) async {}
  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback callback) async {}
}

class _WebView extends PlatformWebViewWidget {
  _WebView(super.params) : super.implementation();
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class _Controller extends PlatformWebViewController {
  _Controller(super.params, this.onReady) : super.implementation();
  final VoidCallback? onReady;
  late JavaScriptChannelParams channel;
  void send(Map<String, Object?> message) => channel.onMessageReceived(
    JavaScriptMessage(message: jsonEncode(message)),
  );
  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {}
  @override
  Future<void> addJavaScriptChannel(JavaScriptChannelParams params) async {
    channel = params;
  }

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async {}
  @override
  Future<void> loadFile(String path) async {
    send({'type': 'engineGlobalReady'});
  }

  @override
  Future<void> runJavaScript(String script) async {
    final id = RegExp(r'"id":"([^"]+)"').firstMatch(script)?.group(1);
    if (id == null) throw StateError('Unexpected rich text command: $script');
    send({
      'type': 'response',
      'id': id,
      'success': true,
      'payload': {'content': ''},
    });
    if (script.contains('"name":"init"')) {
      send({
        'type': 'event',
        'name': 'schemaReady',
        'payload': {'nodes': [], 'marks': [], 'commands': []},
      });
      send({'type': 'event', 'name': 'ready', 'payload': {}});
      send({
        'type': 'event',
        'name': 'stateChanged',
        'payload': {
          'doc': {'type': 'doc', 'pos': 0, 'end': 0, 'content': []},
        },
      });
      onReady?.call();
    }
  }
}

class _DeferredJournal extends PhotoMutationService {
  _DeferredJournal(
    this.paths, {
    required super.api,
    required super.documentsDirectory,
  });
  final Future<List<String>> paths;
  @override
  Future<List<String>> pendingPaths(
    PhotoTarget target,
    String actorId, {
    String? serverBaseUrl,
    List<String> excludeSources = const [],
  }) => paths;
}

class _Thumbnail extends ImageStreamCompleter {
  _Thumbnail() {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(const ui.Color(0xFFFFFFFF), ui.BlendMode.src);
    final picture = recorder.endRecording();
    setImage(ImageInfo(image: picture.toImageSync(1, 1)));
    picture.dispose();
  }
}

const _host = 'https://a.example';
const _a = 'asset0000000001';
const _b = 'asset0000000002';
const _c = 'asset0000000003';
const _x = 'asset0000000004';
const _preview = 'preview00000001';
const _assetUrls = {
  _a: '/api/v1/files/assets/$_a/A.png',
  _b: '/api/v1/files/assets/$_b/B.png',
  _c: '/api/v1/files/assets/$_c/C.png',
  _x: '/api/v1/files/assets/$_x/X.png',
  _preview: '/api/v1/files/assets/$_preview/map.png',
};
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgYPgPAAEDAQAIicLsAAAAAElFTkSuQmCC',
);

class _OfflineDrain extends TrailSync {
  @override
  Future<void> drainIfOnline() async {}
}

class _Images extends ImagePickerPlatform {
  Future<List<XFile>>? picks;

  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) async {
    final result = picks;
    picks = null;
    return await result ?? [];
  }
}

// Exercise production Dio multipart, the journal and ObjectBox. Substitute
// only the HTTP peer and platform surfaces (picker, WebView and map).
class _PhotoServer implements HttpClientAdapter {
  bool uploadsAvailable = true;
  bool rejectUpload = false;
  bool metadataAvailable = true;
  bool coversAvailable = true;
  bool expandPhotos = true;
  Completer<void>? metadataGate;
  Completer<void>? uploadGate;
  final uploadHeld = Completer<void>();
  final metadataStarted = Completer<void>();
  final photos = <String>[_a];
  String markedCover = _a;
  String name = 'Stored hike';
  final submittedNames = <String>[];
  final uploadAttempts = <String>[];
  final deleted = <String>[];
  final coverAttempts = <String?>[];
  final unexpected = <String>[];

  String? get cover =>
      photos.contains(markedCover) &&
          (markedCover != _preview || photos.length == 1)
      ? markedCover
      : photos.firstWhere(
          (id) => id != _preview,
          orElse: () => photos.firstOrNull ?? '',
        );

  Map<String, Object?> trail() => {
    'id': _target.id,
    'collectionId': 'trails',
    'name': name,
    'author': _actor,
    'created': '2026-01-01T00:00:00Z',
    'updated': '2026-01-01T00:00:00Z',
    'photos': [for (final id in photos) _assetUrls[id]],
    'thumbnail': (photos.indexOf(cover ?? '')).clamp(0, photos.length),
    // The asset server adds this expand even without a query parameter.
    if (expandPhotos)
      'expand': {
        'trail_assets_via_trail': [
          for (final id in photos)
            {
              'asset': id,
              'is_thumbnail': id == markedCover,
              'expand': {
                'asset': {
                  'id': id,
                  'collectionId': 'assets',
                  'file': _assetUrls[id]!.split('/').last,
                  'type': 'photo',
                  'storage_mode': 'copy',
                  if (id == _preview)
                    'metadata': {
                      'generated': {'kind': 'route-preview'},
                    },
                },
              },
            },
        ],
      },
  };

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    final method = options.method;
    final data = options.data;
    final form = data is FormData ? data : null;
    final fields = Map<String, String>.fromEntries(form?.fields ?? []);
    const unavailable = {'message': 'temporarily unavailable'};
    ResponseBody reply(Object body, [int status = 200]) =>
        ResponseBody.fromString(
          jsonEncode(body),
          status,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );

    if (method == 'GET') {
      if (path.endsWith('/health')) return reply(unavailable, 503);
      if (path.endsWith('-preference')) return reply([]);
      if (path.endsWith('/category') || path.endsWith('/subcategory')) {
        return reply({
          'items': [],
          'page': 1,
          'perPage': 50,
          'totalItems': 0,
          'totalPages': 0,
        });
      }
    }
    if (method == 'POST' &&
        path == '/api/v1/trail/form/${_target.id}' &&
        fields['id'] == _target.id &&
        form!.files.isEmpty &&
        !fields.keys.any((key) => key.contains('photos'))) {
      submittedNames.add(fields['name']!);
      if (!metadataStarted.isCompleted) metadataStarted.complete();
      await metadataGate?.future;
      if (!metadataAvailable) return reply(unavailable, 503);
      name = fields['name']!;
      return reply(trail());
    }
    if (method == 'PUT' &&
        path == '/api/v1/assets' &&
        fields['trail'] == _target.id) {
      final names = [for (final part in form!.files) part.value.filename!];
      uploadAttempts.addAll(names);
      final bytes = BytesBuilder();
      await for (final chunk in requestStream!) {
        bytes.add(chunk);
      }
      if (names.every((name) => name == 'B.png' || name == 'C.png') &&
          latin1.decode(bytes.takeBytes()).contains(latin1.decode(_png))) {
        if (uploadGate case final gate?) {
          if (!uploadHeld.isCompleted) uploadHeld.complete();
          await gate.future;
        }
        if (rejectUpload) return reply({'message': 'photo too large'}, 413);
        if (!uploadsAvailable) return reply(unavailable, 503);
        final ids = [for (final name in names) name == 'B.png' ? _b : _c];
        photos.addAll(ids);
        return reply([
          for (var i = 0; i < ids.length; i++)
            {'id': ids[i], 'collectionId': 'assets', 'file': names[i]},
        ]);
      }
    }
    if (method == 'DELETE' &&
        path.startsWith('/api/v1/assets/') &&
        options.uri.queryParameters['trail'] == _target.id) {
      final id = options.uri.pathSegments.last;
      deleted.add(id);
      if (photos.remove(id)) return reply({});
    }
    if (method == 'PATCH' && path == '/api/v1/trail/${_target.id}/thumbnail') {
      final id = (data as Map)['asset'] as String?;
      coverAttempts.add(id);
      if (id == null || photos.contains(id)) {
        if (!coversAvailable) return reply(unavailable, 503);
        markedCover = id ?? '';
        return reply({'acknowledged': true});
      }
    }
    unexpected.add('$method $path');
    return reply({'message': 'unexpected request in editor test'}, 400);
  }

  @override
  void close({bool force = false}) {}
}

class _PhotoEditor {
  _PhotoEditor(this.tester, this.store, this.directory);

  // The journal can durably stage a pick when its session is not allowed
  // to send yet. This is separate from the server failing a dispatched PUT.
  bool journalMaySend = true;
  final WidgetTester tester;
  final Store store;
  final Directory directory;
  final server = _PhotoServer();
  final _images = _Images();
  final _webView = _HeadlessWebView();
  final _cachedThumbnails = <ImageProvider>{};
  late final Directory _docs;
  late final _Paths _paths;
  _CapturePeer? _capturePeer;
  late final ProviderContainer _container;
  late final GoRouter _router;
  late final File b;
  late final File c;
  final _picker = find.byType(WandererPhotoPicker);
  State get state => tester.state(find.byType(TrailCreateScreen));
  FormBuilderState get form => tester.state(find.byType(FormBuilder));
  ToastMessage? get lastToast => _container.read(toastProvider).lastOrNull;
  Finder get saveButton =>
      _icon(FontAwesomeIcons.floppyDisk.data, within: find.byType(AppBar));

  PhotoMutationService get journal =>
      _container.read(photoMutationServiceProvider);

  Future<void> mount({
    Trail Function()? readTrail,
    Future<List<String>>? openingPaths,
    bool offlineCapture = false,
    _CapturePeer? capturePeer,
    Locale locale = const Locale('en'),
    DateTime Function()? photoClock,
  }) async {
    _capturePeer = capturePeer;
    _docs = Directory('${directory.path}/docs')..createSync();
    final cache = Directory('${directory.path}/picker')..createSync();
    PathProviderPlatform.instance = _paths = _Paths(
      _docs.path,
      cache: cache.path,
    );
    final previousImages = ImagePickerPlatform.instance;
    ImagePickerPlatform.instance = _images;
    addTearDown(() => ImagePickerPlatform.instance = previousImages);
    WebViewPlatform.instance = _webView;
    b = File('${cache.path}/B.png')..writeAsBytesSync(_png);
    c = File('${cache.path}/C.png')..writeAsBytesSync(_png);
    // Keep thumbnail decoding/network out of the fake-async clock.
    for (final key in <ImageProvider>[
      FileImage(b),
      FileImage(c),
      for (final url in _assetUrls.values)
        CachedNetworkImageProvider('$_host$url?thumb=400x0'),
    ]) {
      _cacheThumbnail(key);
    }

    final host = capturePeer?.host ?? _host;
    final api = Dio(BaseOptions(baseUrl: '$host/api/v1'))
      ..httpClientAdapter = capturePeer == null
          ? server
          : IOHttpClientAdapter(
              createHttpClient: () => _RealHttp().createHttpClient(null),
            );
    addTearDown(() => api.close(force: true));
    store.box<UserEntity>().put(_Auth(host).build()!);
    _container = ProviderContainer(
      overrides: [
        apiProvider.overrideWith(() => _Api(api)),
        authProvider.overrideWith(() => _Auth(host)),
        objectBoxProvider.overrideWithValue(store),
        if (photoClock != null)
          photoQueueClockProvider.overrideWithValue(photoClock),
        mapStyleJsonProvider.overrideWith((ref) => Completer<String>().future),
        if (offlineCapture) trailSyncProvider.overrideWith(_OfflineDrain.new),
        if (openingPaths != null)
          photoMutationServiceProvider.overrideWith(
            (_) => _DeferredJournal(
              openingPaths,
              api: api,
              documentsDirectory: () async => _docs,
            ),
          )
        else if (!journalMaySend)
          photoMutationServiceProvider.overrideWith(
            (_) => PhotoMutationService(
              api: api,
              canSend: (_, _) => journalMaySend,
              documentsDirectory: () async => _docs,
            ),
          ),
      ],
    );
    addTearDown(_container.dispose);
    await _container.read(authProvider.future);
    _router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Text('Home')),
        GoRoute(
          path: '/edit',
          builder: (_, _) => TrailCreateScreen(
            trail: readTrail?.call() ?? Trail.fromJson(server.trail()),
          ),
        ),
        if (capturePeer != null) ...[
          GoRoute(
            path: '/route-planner',
            builder: (context, _) => Scaffold(
              body: TextButton(
                onPressed: () => context.pop(parseGpxSafely(_newTrack)),
                child: const Text('Use planned geometry'),
              ),
            ),
          ),
          GoRoute(
            path: '/waypoint/create',
            builder: (context, route) => Scaffold(
              body: Column(
                children: [
                  TextButton(
                    onPressed: () {
                      final point = route.extra! as Waypoint;
                      context.pop(
                        point.copyWith(
                          localPhotos: [...point.localPhotos, c.path],
                        ),
                      );
                    },
                    child: const Text('Append waypoint photo'),
                  ),
                  TextButton(
                    onPressed: () {
                      final point = route.extra! as Waypoint;
                      context.pop(
                        point.copyWith(
                          localPhotos: point.localPhotos
                              .take(point.localPhotos.length - 1)
                              .toList(),
                          removedPendingPhotos: [
                            ...point.removedPendingPhotos,
                            point.localPhotos.last,
                          ],
                        ),
                      );
                    },
                    child: const Text('Remove last waypoint photo'),
                  ),
                  TextButton(
                    onPressed: () => context.pop(
                      (route.extra! as Waypoint).copyWith(name: 'New child'),
                    ),
                    child: const Text('Use new waypoint'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
    addTearDown(_router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: _container,
        child: MaterialApp.router(
          routerConfig: _router,
          localizationsDelegates: const [
            FormBuilderLocalizations.delegate,
            ...AppLocalizations.localizationsDelegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          locale: locale,
        ),
      ),
    );
  }

  Future<void> open({bool waitForHydration = true}) async {
    final ready = Completer<void>();
    _webView.onReady = ready.complete;
    await tester.runAsync(() async {
      unawaited(_router.push<void>('/edit'));
      await _until(() => ready.isCompleted, 'editor mount');
      if (waitForHydration) {
        // Serialize with the editor's read of this same target.
        var read = false;
        final pending = journal
            .pendingPaths(_target, _actor)
            .whenComplete(() => read = true);
        await _until(() => read, 'journal read');
        await pending;
      }
    });
    await frames();
  }

  Future<void> leave() async {
    await tester.tap(find.byType(BackButtonIcon));
    await frames();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Home'), findsOneWidget);
  }

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox.shrink());
    expect(server.unexpected, isEmpty);
  }

  Future<void> frames() async {
    await _pump();
    await _pump(const Duration(milliseconds: 500));
    await _pump();
  }

  void _cacheThumbnail(ImageProvider key) {
    if (!_cachedThumbnails.add(key)) return;
    PaintingBinding.instance.imageCache.putIfAbsent(key, _Thumbnail.new);
    addTearDown(() => PaintingBinding.instance.imageCache.evict(key));
  }

  Future<void> _pump([Duration? duration]) {
    // A save may move the visible selection onto a new managed file. Decode
    // neither copy asynchronously as it can be removed by the very next save.
    for (final file in _docs.listSync(recursive: true).whereType<File>()) {
      if (file.path.endsWith('.png')) _cacheThumbnail(FileImage(file));
    }
    if (_capturePeer case final peer?) {
      for (final photos in peer.photos.values) {
        for (final photo in photos) {
          for (final size in [200, 400]) {
            _cacheThumbnail(
              CachedNetworkImageProvider('${peer.host}$photo?thumb=${size}x0'),
            );
          }
        }
      }
    }
    return tester.pump(duration);
  }

  Future<void> _until(
    bool Function() isReady,
    String operation, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final watch = Stopwatch()..start();
    while (!isReady()) {
      if (watch.elapsed > timeout) {
        throw TimeoutException(
          '$operation: writes=${server.submittedNames}, '
          'uploads=${server.uploadAttempts}, cover=${server.coverAttempts}, '
          'unexpected=${server.unexpected}',
        );
      }
      await _pump(const Duration(milliseconds: 16));
      if (!isReady())
        await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Finder _icon(IconData icon, {Finder? within}) => find.descendant(
    of: within ?? _picker,
    matching: find.byWidgetPredicate((w) => w is FaIcon && w.icon == icon),
  );

  List<String> get tiles => [
    for (final photo in tester.widgetList<WandererPhoto>(
      find.descendant(of: _picker, matching: find.byType(WandererPhoto)),
    ))
      photo.path ?? photoAssetId(photo.url!)!,
  ];

  Future<void> openNativePicker(Future<List<XFile>> result) async {
    _images.picks = result;
    final add = _icon(FontAwesomeIcons.plus.data);
    await tester.ensureVisible(add);
    await frames();
    await tester.tap(add);
    await frames();
    expect(_images.picks, isNull);
  }

  Future<void> pick(List<File> files) async {
    await openNativePicker(
      Future.value([for (final file in files) XFile(file.path)]),
    );
    expect(tiles, containsAll(files.map((file) => file.path)));
  }

  Future<void> remove(String photo, {bool blocked = false}) async {
    final index = tiles.indexOf(photo);
    expect(index, isNonNegative);
    final button = _icon(FontAwesomeIcons.xmark.data).at(index);
    await tester.ensureVisible(button);
    await frames();
    await tester.tap(button, warnIfMissed: !blocked);
    await frames();
  }

  Future<void> chooseNextCover({String? photo}) async {
    final button = photo == null
        ? _icon(FontAwesomeIcons.star.data)
        : find.descendant(
            of: _tile(photo),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is FaIcon &&
                  (w.icon == FontAwesomeIcons.star.data ||
                      w.icon == FontAwesomeIcons.solidStar.data),
            ),
          );
    await tester.ensureVisible(button);
    await frames();
    await tester.tap(button);
    await frames();
  }

  Finder _tile(String reference) {
    final index = tiles.indexOf(photoAssetId(reference) ?? reference);
    expect(index, isNonNegative);
    return find.ancestor(
      of: find
          .descendant(of: _picker, matching: find.byType(WandererPhoto))
          .at(index),
      matching: find.byWidgetPredicate(
        (w) => w is SizedBox && w.width == 96 && w.height == 96,
      ),
    );
  }

  Finder coverStar(String reference) {
    final label = AppLocalizations.of(tester.element(_picker))!.photo_cover;
    return find.descendant(
      of: _tile(reference),
      matching: find.byTooltip(label),
    );
  }

  void expectCover(String reference) {
    expect(form.fields['photo_cover']!.value, reference);
    expect(coverStar(reference), findsOneWidget);
  }

  Future<void> save(
    ToastType? expected, {
    Future<void> Function()? during,
    bool? clean = true,
  }) async {
    final oldToasts = _container.read(toastProvider).map((t) => t.id).toSet();
    final button = saveButton;
    expect(button.hitTestable(), findsOneWidget);
    ToastMessage? savedToast;
    await tester.runAsync(() async {
      await tester.tap(button);
      if (during != null) await during();
      await _until(() {
        final latest = lastToast;
        if (latest == null || oldToasts.contains(latest.id)) return false;
        savedToast = latest;
        return true;
      }, 'save outcome');
    });
    if (expected != null) expect(savedToast?.type, expected);
    await frames();
    if (clean != null) expect(form.isDirty, !clean);
  }

  Future<List<String>> pending() async =>
      (await tester.runAsync(() => journal.pendingPaths(_target, _actor)))!;

  Future<String> queueB() async {
    final result = (await tester.runAsync(
      () =>
          PhotoMutationService(
            api: _container.read(apiProvider),
            canSend: (_, _) => false,
            documentsDirectory: () async => _docs,
          ).apply(
            target: _target,
            actorId: _actor,
            newPhotos: [b.path],
            existingPhotos: [for (final id in server.photos) _assetUrls[id]!],
          ),
    ))!;
    return result.pendingPaths.single;
  }

  Future<void> recover() async {
    journalMaySend = true;
    server.uploadsAvailable = true;
  }

  Future<void> recoverAndDrain() async {
    await recover();
    await tester.runAsync(() => journal.drain(_actor));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory thumbnailCache;
  late Directory directory;
  late PathProviderPlatform oldPaths;
  late WebViewPlatform? oldWebView;
  late Store store;

  setUpAll(() async {
    // The image cache is a singleton. Its asynchronous disk setup must not
    // capture a per-test picker directory that teardown can remove.
    thumbnailCache = Directory.systemTemp.createTempSync('trail-editor-cache-');
    final paths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(thumbnailCache.path);
    try {
      final cache = WandererImageCacheManager();
      await cache.config.fileSystem.createFile('fixture-ready');
      await cache.getFileFromCache('fixture-ready');
    } finally {
      PathProviderPlatform.instance = paths;
    }
  });
  tearDownAll(() async {
    await WandererImageCacheManager().dispose();
    await thumbnailCache.delete(recursive: true);
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('trail-editor-rehydrate-');
    oldPaths = PathProviderPlatform.instance;
    oldWebView = WebViewPlatform.instance;
    store = await openStore(directory: '${directory.path}/database');
  });
  tearDown(() async {
    store.close();
    PathProviderPlatform.instance = oldPaths;
    if (oldWebView != null) WebViewPlatform.instance = oldWebView!;
    await directory.delete(recursive: true);
  });

  void cacheThumbnail(String path) {
    final key = FileImage(File(path));
    PaintingBinding.instance.imageCache.putIfAbsent(key, _Thumbnail.new);
    addTearDown(() => PaintingBinding.instance.imageCache.evict(key));
  }

  _captureTests(() => store, () => directory);
  _captureReviewTests(() => store, () => directory);

  for (final hasPending in [false, true]) {
    testWidgets(
      'opening a server trail with ${hasPending ? 'pending photos' : 'an empty journal'} leaves no discard prompt',
      (tester) async {
        final edit = _PhotoEditor(tester, store, directory);
        edit.server.photos.clear();
        await edit.mount();
        try {
          final pending = [if (hasPending) await edit.queueB()];
          await edit.open();
          expect(edit.form.fields['photos']!.value, pending);
          expect(edit.form.fields['photos']!.isDirty, isFalse);
          expect(edit.form.isDirty, isFalse);
          expect(edit.tiles, pending);
          await edit.leave();
        } finally {
          await edit.close();
        }
      },
    );
  }
  testWidgets('late pending photos preserve picks the user already changed', (
    tester,
  ) async {
    final edit = _PhotoEditor(tester, store, directory);
    edit.server.photos.clear();
    final ready = Completer<List<String>>();
    await edit.mount(openingPaths: ready.future);
    try {
      final pending = await edit.queueB();
      await edit.open(waitForHydration: false);
      await edit.pick([edit.c]);
      ready.complete([pending]);
      await edit.frames();
      expect(edit.form.fields['photos']!.value, [edit.c.path, pending]);
      expect(edit.form.fields['photos']!.isDirty, isTrue);
      expect(edit.tiles, [edit.c.path, pending]);
      await tester.tap(find.byType(BackButtonIcon));
      await edit.frames();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await edit.frames();
    } finally {
      await edit.close();
    }
  });

  for (final reopen in [false, true]) {
    testWidgets(
      'save deletes only A and retains uploaded B (${reopen ? 'reopen' : 'same editor'})',
      (tester) async {
        final edit = _PhotoEditor(tester, store, directory);
        await edit.mount();
        try {
          await edit.open();
          final originalEditor = edit.state;
          await edit.pick([edit.b]);
          await edit.chooseNextCover();
          await edit.save(ToastType.success);
          expect(edit.server.photos, [_a, _b]);
          if (reopen) {
            await edit.leave();
            await edit.open();
            expect(edit.state, isNot(same(originalEditor)));
          } else {
            expect(edit.state, same(originalEditor));
          }
          await edit.remove(_a);
          final canDiscardSilently = tester
              .widget<PopScope>(
                find.descendant(
                  of: find.byType(TrailCreateScreen),
                  matching: find.byWidgetPredicate((w) => w is PopScope),
                ),
              )
              .canPop;
          await edit.save(ToastType.success);
          expect(edit.server.deleted, [_a]);
          if (!reopen) expect(canDiscardSilently, isFalse);
          expect(edit.server.photos, [_b]);
          expect(edit.tiles, [_b]);
          edit.expectCover(_assetUrls[_b]!);
          expect(edit.form.fields['photos']!.value, isEmpty);
          await edit.save(ToastType.success);
          expect(edit.server.deleted, [_a]);
          expect(edit.server.uploadAttempts, ['B.png']);
          expect(edit.server.coverAttempts, [_b]);
          await edit.leave();
          await edit.open();
          expect(edit.tiles, [_b]);
          edit.expectCover(_assetUrls[_b]!);
        } finally {
          await edit.close();
        }
      },
    );
  }

  for (final maySend in [false, true]) {
    testWidgets(
      'cancel pending B after ${maySend ? 'PUT /assets 503' : 'a session fence'}',
      (tester) async {
        final edit = _PhotoEditor(tester, store, directory);
        edit.journalMaySend = maySend;
        edit.server.uploadsAvailable = !maySend;
        await edit.mount();
        try {
          await edit.open();
          await edit.pick([edit.b, if (!maySend) edit.c]);
          await edit.save(ToastType.warning);
          final paths = await edit.pending();
          expect(paths, hasLength(maySend ? 1 : 2));
          final managedB = paths.first;
          expect(
            managedB,
            startsWith('${directory.path}/docs/photo-mutations/'),
          );
          expect(File(managedB).readAsBytesSync(), _png);
          final preRemoval = edit.tiles;
          final uploadedBeforeRemoval = List.of(edit.server.uploadAttempts);
          expect(uploadedBeforeRemoval, maySend ? ['B.png'] : isEmpty);
          await edit.remove(preRemoval[1]);
          // The actual upload route recovers before the second save. It must
          // not retry B, even when able to accept it again.
          if (maySend) edit.server.uploadsAvailable = true;
          await edit.save(maySend ? ToastType.success : ToastType.warning);
          final pendingAfterRemoval = await edit.pending();
          final copySurvived = File(managedB).existsSync();
          final visibleAfterRemoval = edit.tiles;
          final jobLeft = await tester.runAsync(
            () => edit.journal.hasJob(_target, _actor),
          );
          await edit.recoverAndDrain();
          expect(
            {
              'pending': pendingAfterRemoval,
              'put': edit.server.uploadAttempts
                  .skip(uploadedBeforeRemoval.length)
                  .toList(),
              'server': edit.server.photos,
            },
            {
              'pending': paths.skip(1).toList(),
              'put': [if (!maySend) 'C.png'],
              'server': [_a, if (!maySend) _c],
            },
          );
          expect(preRemoval, [_a, ...paths]);
          expect(visibleAfterRemoval, [_a, ...paths.skip(1)]);
          expect(copySurvived, isFalse);
          expect(jobLeft, !maySend);
          expect(edit.b.readAsBytesSync(), _png);
          expect(edit.server.deleted, isEmpty);
          expect(await edit.pending(), isEmpty);
        } finally {
          await edit.close();
        }
      },
    );
  }

  testWidgets(
    'failed journal cancellation stays dirty and retries B by managed path',
    (tester) async {
      final edit = _PhotoEditor(tester, store, directory);
      edit.journalMaySend = false;
      await edit.mount();
      try {
        await edit.open();
        await edit.pick([edit.b]);
        await edit.save(ToastType.warning);
        final managed = (await edit.pending()).single;
        final writeBlocker = Directory(
          '${File(managed).parent.path}/trail-${_target.id}.json.tmp',
        )..createSync();
        await edit.remove(edit.tiles.last);
        try {
          await edit.save(ToastType.error, clean: false);
          expect(edit.tiles, [_a]);
          expect(File(managed).existsSync(), isTrue);
        } finally {
          writeBlocker.deleteSync();
        }
        await edit.save(ToastType.success);
        expect(await edit.pending(), isEmpty);
        expect(File(managed).existsSync(), isFalse);
        expect(edit.b.readAsBytesSync(), _png);
      } finally {
        await edit.close();
      }
    },
  );

  testWidgets('a failed metadata save preserves the selected draft for retry', (
    tester,
  ) async {
    final edit = _PhotoEditor(tester, store, directory);
    await edit.mount();
    try {
      await edit.open();
      await edit.pick([edit.b]);
      await edit.remove(_a);
      edit.server.metadataAvailable = false;
      await edit.save(ToastType.error, clean: false);
      expect(edit.server.deleted, isEmpty);
      expect(edit.server.uploadAttempts, isEmpty);
      expect(edit.tiles, [edit.b.path]);
      edit.expectCover(edit.b.path);
      edit.server.metadataAvailable = true;
      await edit.save(ToastType.success);
      expect(edit.tiles, [_b]);
      expect(edit.server.deleted, [_a]);
      edit.expectCover(_assetUrls[_b]!);
    } finally {
      await edit.close();
    }
  });

  testWidgets('queued cover B stays selected on its managed copy beside A', (
    tester,
  ) async {
    final edit = _PhotoEditor(tester, store, directory);
    edit.journalMaySend = false;
    await edit.mount();
    try {
      await edit.open();
      await edit.pick([edit.b]);
      await edit.chooseNextCover();
      await edit.save(ToastType.warning);
      final managedB = (await edit.pending()).single;
      expect(edit.tiles, [_a, managedB]);
      expect(edit.server.cover, _a);
      edit.expectCover(managedB);
      expect(edit.form.fields['photo_cover']!.isDirty, isFalse);
      await edit.pick([edit.c]);
      edit.expectCover(managedB);
      expect(edit.form.fields['photo_cover']!.isDirty, isFalse);
      await edit.save(ToastType.warning);
      await edit.remove((await edit.pending()).last);
      edit.expectCover(managedB);
      expect(edit.form.fields['photo_cover']!.isDirty, isFalse);
      await edit.save(ToastType.warning);
      expect(edit.server.coverAttempts, isEmpty);
      await edit.recoverAndDrain();
      expect(edit.server.coverAttempts, [_b]);
      expect(edit.server.cover, _b);
      await edit.save(ToastType.success);
      expect(edit.tiles, [_a, _b]);
      edit.expectCover(_assetUrls[_b]!);
      expect(edit.server.uploadAttempts, ['B.png']);
    } finally {
      await edit.close();
    }
  });

  testWidgets('choosing confirmed A overrides queued cover B', (tester) async {
    final edit = _PhotoEditor(tester, store, directory);
    edit.journalMaySend = false;
    await edit.mount();
    try {
      await edit.open();
      await edit.pick([edit.b]);
      await edit.chooseNextCover();
      await edit.save(ToastType.warning);
      await edit.chooseNextCover(photo: _assetUrls[_a]!);
      await edit.save(ToastType.warning);
      edit.expectCover(_assetUrls[_a]!);
      await edit.recoverAndDrain();
      expect(edit.server.coverAttempts, [_a]);
      expect(edit.server.photos, [_a, _b]);
      expect(edit.server.uploadAttempts, ['B.png']);
    } finally {
      await edit.close();
    }
  });

  testWidgets('removing the queued cover restores A without uploading B', (
    tester,
  ) async {
    final edit = _PhotoEditor(tester, store, directory);
    edit.journalMaySend = false;
    await edit.mount();
    try {
      await edit.open();
      await edit.pick([edit.b]);
      await edit.chooseNextCover();
      await edit.save(ToastType.warning);
      final managedB = (await edit.pending()).single;
      edit.expectCover(managedB);
      await edit.remove(managedB);
      await edit.save(ToastType.success);
      edit.expectCover(_assetUrls[_a]!);
      await edit.recoverAndDrain();
      expect(edit.server.coverAttempts, isEmpty);
      expect(edit.server.uploadAttempts, isEmpty);
      expect(File(managedB).existsSync(), isFalse);
      expect(edit.b.readAsBytesSync(), _png);
    } finally {
      await edit.close();
    }
  });

  for (final (description, removeA, chooseX) in [
    ('restores non-first A without a cover PATCH', false, false),
    ('repairs to X when committed A was also removed', true, false),
    ('allows an explicit replacement with X', false, true),
  ]) {
    testWidgets('removing selected pending B $description', (tester) async {
      final edit = _PhotoEditor(tester, store, directory);
      edit.server.photos.insert(0, _x);
      edit.journalMaySend = false;
      await edit.mount();
      try {
        await edit.open();
        expect(edit.tiles, [_x, _a]);
        edit.expectCover(_assetUrls[_a]!);
        await edit.pick([edit.b]);
        await edit.chooseNextCover(photo: edit.b.path);
        await edit.save(ToastType.warning);
        final managedB = (await edit.pending()).single;
        expect(managedB, isNot(edit.b.path));
        expect(File(managedB).readAsBytesSync(), _png);
        edit.expectCover(managedB);

        if (removeA) {
          await edit.remove(_a);
          edit.expectCover(managedB);
        }
        await edit.remove(managedB);
        final fallback = _assetUrls[removeA ? _x : _a]!;
        final immediateCover = edit.form.fields['photo_cover']!.value;
        final immediateStars = edit.coverStar(fallback).evaluate().length;
        if (chooseX) await edit.chooseNextCover(photo: _assetUrls[_x]!);

        // The server can accept a cover write during this save. Capture both
        // the immediate picker state and any PATCH rather than stopping at
        // the first incorrect star.
        await edit.recover();
        await edit.save(ToastType.success);
        expect(await edit.pending(), isEmpty);
        expect(File(managedB).existsSync(), isFalse);
        final expectedCover = removeA || chooseX ? _x : _a;
        final expectedUrl = _assetUrls[expectedCover]!;
        final savedCover = edit.form.fields['photo_cover']!.value;
        final savedStars = edit.coverStar(expectedUrl).evaluate().length;
        await edit.recoverAndDrain();
        await edit.frames();

        expect(
          {
            if (!chooseX) 'immediate cover': immediateCover,
            if (!chooseX) 'immediate stars on fallback': immediateStars,
            'saved cover': savedCover,
            'saved stars on expected cover': savedStars,
            'server cover': edit.server.cover,
            'cover PATCHes': edit.server.coverAttempts,
          },
          {
            if (!chooseX) 'immediate cover': fallback,
            if (!chooseX) 'immediate stars on fallback': 1,
            'saved cover': expectedUrl,
            'saved stars on expected cover': 1,
            'server cover': expectedCover,
            'cover PATCHes': [if (removeA || chooseX) _x],
          },
        );
        edit.expectCover(expectedUrl);
        expect(await edit.pending(), isEmpty);
        expect(edit.server.photos, [_x, if (!removeA) _a]);
        expect(edit.server.deleted, [if (removeA) _a]);
        expect(edit.server.uploadAttempts, isEmpty);
        expect(edit.b.readAsBytesSync(), _png);
      } finally {
        await edit.close();
      }
    });
  }

  testWidgets('removing selected pending B skips an ineligible preview cover', (
    tester,
  ) async {
    final edit = _PhotoEditor(tester, store, directory);
    edit.server
      ..photos[0] = _preview
      ..markedCover = _preview;
    edit.journalMaySend = false;
    await edit.mount();
    try {
      await edit.open();
      edit.expectCover(_assetUrls[_preview]!);
      await edit.pick([edit.b]);
      await edit.save(ToastType.warning);
      final managedB = (await edit.pending()).single;
      edit.expectCover(managedB);
      await edit.pick([edit.c]);
      await edit.remove(managedB);
      edit.expectCover(edit.c.path);
      await edit.recover();
      await edit.save(ToastType.success);
      edit.expectCover(_assetUrls[_c]!);
      expect(edit.server.uploadAttempts, ['C.png']);
      expect(edit.server.coverAttempts, [_c]);
    } finally {
      await edit.close();
    }
  });

  for (final rejected in [true, false]) {
    testWidgets(
      'queued cover falls back to A on ${rejected ? 'upload rejection' : 'unconfirmed cover after upload'}',
      (tester) async {
        final edit = _PhotoEditor(tester, store, directory);
        edit.journalMaySend = false;
        await edit.mount();
        try {
          await edit.open();
          await edit.pick([edit.b]);
          await edit.chooseNextCover();
          await edit.save(ToastType.warning);
          final managedB = (await edit.pending()).single;
          edit.expectCover(managedB);

          edit.server.rejectUpload = rejected;
          edit.server.coversAvailable = false;
          await edit.recover();
          await edit.save(ToastType.warning);
          edit.expectCover(_assetUrls[_a]!);
          expect(edit.tiles, [_a, if (!rejected) _b]);
          expect(edit.server.uploadAttempts, ['B.png']);
          expect(edit.server.coverAttempts, [if (!rejected) _b]);
          expect(await edit.pending(), isEmpty);
          expect(File(managedB).existsSync(), isFalse);
        } finally {
          await edit.close();
        }
      },
    );
  }

  for (final expand in [true, false]) {
    testWidgets(
      'saved cover prefers a real asset when preview expand is ${expand ? 'present' : 'omitted'}',
      (tester) async {
        final edit = _PhotoEditor(tester, store, directory);
        edit.server.photos
          ..clear()
          ..add(_preview);
        edit.server.markedCover = _preview;
        edit.server.coversAvailable = false;
        await edit.mount();
        try {
          await edit.open();
          edit.expectCover(_assetUrls[_preview]!);
          edit.server.expandPhotos = expand;
          await edit.pick([edit.b]);
          await edit.save(ToastType.warning);
          expect(edit.tiles, [_preview, _b]);
          edit.expectCover(_assetUrls[_b]!);
          expect(find.byTooltip('Use as cover'), findsNothing);
          expect(edit.server.coverAttempts, [_b]);
        } finally {
          await edit.close();
        }
      },
    );
  }

  testWidgets(
    'unrelated local edits do not replace queued cover C with no server photo',
    (tester) async {
      final edit = _PhotoEditor(tester, store, directory);
      edit.journalMaySend = false;
      edit.server.photos.clear();
      await edit.mount();
      try {
        await edit.open();
        await edit.pick([edit.b, edit.c]);
        await edit.save(ToastType.warning);
        final managed = await edit.pending();
        expect(managed, hasLength(2));
        // Both are still pending; request C as the cover.
        await edit.chooseNextCover(photo: edit.tiles.last);
        await edit.save(ToastType.warning);
        final displayedCover = edit.form.fields['photo_cover']!.value;
        final extra = File('${edit.c.parent.path}/extra.png')
          ..writeAsBytesSync(_png);
        await edit.pick([extra]);
        final coverDirtyAfterAdd = edit.form.fields['photo_cover']!.isDirty;
        await edit.save(ToastType.warning);
        await edit.remove((await edit.pending()).last);
        final coverDirtyAfterRemove = edit.form.fields['photo_cover']!.isDirty;
        await edit.save(ToastType.warning);
        await edit.recoverAndDrain();
        expect(edit.server.coverAttempts, [_c]);
        expect(displayedCover, managed.last);
        expect(coverDirtyAfterAdd, isFalse);
        expect(coverDirtyAfterRemove, isFalse);
        expect(edit.server.photos, [_b, _c]);
        await edit.save(ToastType.success);
        edit.expectCover(_assetUrls[_c]!);
      } finally {
        await edit.close();
      }
    },
  );

  testWidgets(
    'local capture reopens the picker selection with its managed copy',
    (tester) async {
      final edit = _PhotoEditor(tester, store, directory);
      await edit.mount(
        readTrail: () => Trail.empty().copyWith(name: 'Local hike'),
        offlineCapture: true,
      );
      try {
        await edit.open();
        edit.form.fields['name']!.didChange('Local hike unsaved');
        await tester.tap(find.byType(BackButtonIcon));
        await edit.frames();
        expect(
          find.text('Discard this trail and its changes?'),
          findsOneWidget,
        );
        await tester.tap(find.text('Cancel'));
        await edit.frames();
        await edit.pick([edit.b]);
        await edit.save(ToastType.success);
        final managed = store
            .box<TrailEntity>()
            .getAll()
            .single
            .localPhotos
            .single;
        expect(managed, startsWith('${directory.path}/docs/unsynced/'));
        expect(edit.tiles, [managed]);
        edit.expectCover(managed);
        edit.form.fields['name']!.didChange('Local hike with unsaved changes');
        await tester.tap(find.byType(BackButtonIcon));
        await edit.frames();
        expect(
          (tester.widget<AlertDialog>(find.byType(AlertDialog)).content as Text)
              .data,
          'Discard unsaved changes?',
        );
        await tester.tap(find.text('Cancel'));
        await edit.frames();
        expect(File(managed).readAsBytesSync(), _png);
        await edit.remove(managed);
        await edit.save(ToastType.success);
        expect(store.box<TrailEntity>().getAll().single.localPhotos, isEmpty);
        expect(edit.tiles, isEmpty);
        expect(edit.form.fields['photo_cover']!.value, isNull);
        expect(File(managed).existsSync(), isFalse);
        expect(edit.b.readAsBytesSync(), _png);
        expect(edit.server.submittedNames, isEmpty);
      } finally {
        await edit.close();
      }
    },
  );

  testWidgets(
    'late hydration keeps an in-flight native pick and a removed web photo',
    (tester) async {
      final edit = _PhotoEditor(tester, store, directory);
      final opening = Completer<List<String>>();
      final native = Completer<List<XFile>>();
      await edit.mount(openingPaths: opening.future);
      try {
        await edit.open(waitForHydration: false);
        await edit.openNativePicker(native.future);
        await edit.remove(_a);
        // Supply a known pending path independently of the image picker.
        final pending = '${directory.path}/docs/from-journal.png';
        File(pending).writeAsBytesSync(_png);
        cacheThumbnail(pending);
        opening.complete([pending]);
        await edit.frames();
        native.complete([XFile(edit.c.path)]);
        await edit.frames();
        expect(tester.takeException(), isNull);
        expect(edit.tiles, [pending, edit.c.path]);
        expect(edit.form.fields['photos']!.value, [pending, edit.c.path]);
        expect(edit.form.isDirty, isTrue);
      } finally {
        await edit.close();
      }
    },
  );

  testWidgets(
    'a save waits for the opening photo read and does not restore a removed job',
    (tester) async {
      final edit = _PhotoEditor(tester, store, directory);
      final opening = Completer<List<String>>();
      late String managed;
      await edit.mount(
        readTrail: () =>
            Trail.fromJson(edit.server.trail())
                .copyWith(localPhotos: [managed]),
        openingPaths: opening.future,
      );
      try {
        managed = await edit.queueB();
        cacheThumbnail(managed);
        await edit.open(waitForHydration: false);
        await edit.remove(managed);
        late List<String> writesBeforeHydration;
        await edit.save(
          ToastType.success,
          during: () async {
            // Let an unordered save reach its HTTP peer; the ordered one
            // cannot submit anything until we release this opening read.
            await edit.server.metadataStarted.future.timeout(
              const Duration(milliseconds: 150),
              onTimeout: () {},
            );
            writesBeforeHydration = List.of(edit.server.submittedNames);
            opening.complete([managed]);
          },
        );
        expect(writesBeforeHydration, isEmpty);
        expect(edit.tiles, [_a]);
        expect(File(managed).existsSync(), isFalse);
        expect(edit.server.uploadAttempts, isEmpty);
        expect(edit.b.readAsBytesSync(), _png);
      } finally {
        await edit.close();
      }
    },
  );

  testWidgets(
    'save times out behind a held photo drain, preserves the draft, and retries',
    (tester) async {
      final edit = _PhotoEditor(tester, store, directory);
      edit.server.uploadsAvailable = false;
      await edit.mount();
      Completer<void>? gate;
      Future<PhotoMutationResult>? draining;
      try {
        final managedB = await edit.queueB();
        final held = await tester.runAsync(() async {
          gate = edit.server.uploadGate = Completer<void>();
          draining = edit.journal.drain(_actor);
          await edit._until(
            () => edit.server.uploadHeld.isCompleted,
            'upload holding the journal lock',
          );
          return true;
        });
        expect(held, isTrue);
        await edit.open(waitForHydration: false);
        edit.form.fields['name']!.didChange('Unsaved before timeout');
        final l10n = AppLocalizations.of(tester.element(edit.saveButton))!;
        await tester.tap(edit.saveButton);
        await edit._pump(const Duration(seconds: 4));
        expect(edit.saveButton, findsNothing);
        expect(edit.server.submittedNames, isEmpty);
        await edit._pump(const Duration(seconds: 2));
        await edit.frames();
        expect(edit.saveButton.hitTestable(), findsOneWidget);
        expect(edit.lastToast?.type, ToastType.error);
        expect(edit.lastToast?.text, l10n.error_saving_trail);
        expect(edit.form.isDirty, isTrue);
        expect(edit.form.fields['name']!.value, 'Unsaved before timeout');
        expect(edit.server.submittedNames, isEmpty);
        expect(edit.server.uploadAttempts, ['B.png']);
        expect(File(managedB).existsSync(), isTrue);

        // A timed-out click must not later submit a stale snapshot. The
        // original drain still owns the request; it has not been cancelled.
        await edit.pick([edit.c]);
        edit.form.fields['name']!.didChange('Edited while drain was held');
        await tester.runAsync(() async {
          gate!.complete();
          expect((await draining!).pending, isTrue);
          await edit._until(
            () => edit.tiles.contains(managedB),
            'late opening photo read',
          );
        });
        expect(edit.tiles, [_a, edit.c.path, managedB]);
        expect(edit.form.fields['name']!.value, 'Edited while drain was held');
        expect(edit.server.submittedNames, isEmpty);

        await edit.remove(managedB);
        edit.server.uploadsAvailable = true;
        await edit.save(ToastType.success);
        expect(edit.server.submittedNames, ['Edited while drain was held']);
        expect(edit.server.uploadAttempts, ['B.png', 'C.png']);
        expect(edit.tiles, [_a, _c]);
        expect(File(managedB).existsSync(), isFalse);
        expect(edit.b.readAsBytesSync(), _png);
      } finally {
        await edit.close();
        if (gate?.isCompleted == false) gate!.complete();
        if (draining != null) await tester.runAsync(() => draining!);
      }
    },
  );

  testWidgets('save refuses a failed opening read without clearing the draft', (
    tester,
  ) async {
    final edit = _PhotoEditor(tester, store, directory);
    final opening = Completer<List<String>>();
    await edit.mount(openingPaths: opening.future);
    try {
      await edit.open(waitForHydration: false);
      await edit.pick([edit.b]);
      opening.completeError(const FileSystemException('failed read'));
      await edit.frames();
      await edit.save(ToastType.error, clean: false);
      expect(edit.server.submittedNames, isEmpty);
      expect(edit.server.uploadAttempts, isEmpty);
      expect(edit.tiles, [_a, edit.b.path]);
    } finally {
      await edit.close();
    }
  });

  testWidgets(
    'accept a save snapshot without losing newer form input or stale native picking',
    (tester) async {
      final edit = _PhotoEditor(tester, store, directory);
      final metadata = Completer<void>();
      final native = Completer<List<XFile>>();
      await edit.mount();
      try {
        await edit.open();
        await edit.pick([edit.b]);
        await edit.openNativePicker(native.future);
        edit.server.metadataGate = metadata;
        late List<String> duringSave;
        await edit.save(
          ToastType.success,
          clean: null,
          during: () async {
            await edit._until(
              () => edit.server.submittedNames.isNotEmpty,
              'metadata in flight',
            );
            await edit.remove(_a, blocked: true);
            duringSave = edit.tiles;
            edit.form.fields['name']!.didChange('Newer draft');
            metadata.complete();
          },
        );
        native.complete([XFile(edit.c.path)]);
        await edit.frames();
        expect(tester.takeException(), isNull);
        expect(duringSave, [_a, edit.b.path]);
        expect(edit.tiles, [_a, _b]);
        expect(edit.server.submittedNames, ['Stored hike']);
        expect(edit.form.fields['name']!.value, 'Newer draft');
        expect(edit.form.isDirty, isTrue);
        await edit.save(ToastType.success);
        expect(edit.server.submittedNames, ['Stored hike', 'Newer draft']);
        expect(edit.server.uploadAttempts, ['B.png']);
        expect(edit.server.deleted, isEmpty);
      } finally {
        await edit.close();
      }
    },
  );
}
