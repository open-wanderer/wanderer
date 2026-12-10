part of 'trail_photo_rehydration_test.dart';

const _captureKey = 'local-80-1';
const _scenicKey = 'local-81-1';
const _ridgeKey = 'local-81-2';
const _captureAccount = 'user00000000001';
const _routeId = 'trail0000000001';
const _scenicId = 'point0000000001';
const _ridgeId = 'point0000000002';
const _stamp = '2026-01-01T00:00:00Z';
const _oldTrack =
    '<gpx version="1.1" creator="recorder"><trk><trkseg>'
    '<trkpt lat="46" lon="7"><ele>400</ele></trkpt>'
    '<trkpt lat="46.1" lon="7.1"><ele>500</ele></trkpt>'
    '</trkseg></trk></gpx>';
const _newTrack =
    '<gpx version="1.1" creator="planner"><trk><trkseg>'
    '<trkpt lat="47" lon="8"><ele>600</ele></trkpt>'
    '<trkpt lat="47.1" lon="8.2"><ele>750</ele></trkpt>'
    '</trkseg></trk></gpx>';

class _RealHttp extends HttpOverrides {}

class _HeldResponse {
  final arrived = Completer<void>();
  final release = Completer<void>();
  Future<void> hold() async {
    arrived.complete();
    await release.future;
  }

  void finish() {
    if (!release.isCompleted) release.complete();
  }
}

typedef _Part = ({String value, String? filename});
typedef _TrailForm = ({Map<String, String> fields, String? gpx, String path});

/// A socket peer, not a provider override: capture only the real parsed
/// multipart/JSON requests, and hold responses at explicit write boundaries.
class _CapturePeer {
  _CapturePeer(this.http) {
    http.listen(_handle);
  }

  final HttpServer http;
  String get host => 'http://127.0.0.1:${http.port}';
  final create = <_TrailForm>[];
  final edits = <_TrailForm>[];
  final childWrites = <String>[];
  final children = <String, Map<String, dynamic>>{};
  final unexpected = <String>[];
  final uploads = <({String target, String name, String bytes})>[];
  final photos = <String, List<String>>{};
  final route = <String, dynamic>{};
  _HeldResponse? createGate;
  _HeldResponse? childGate;
  _HeldResponse? editGate;
  _HeldResponse? healthGate;
  void Function(String)? beforeChildReply;
  int healthRequests = 0;
  bool failRoutePhotos = false;
  bool failChildDelete = false;
  final photoDeletes = <String>[];
  bool offline = false;
  bool failRidge = false;
  Map<String, Object?>? editStats;
  Map<String, Object?>? replyGPX;

  Future<void> close() async {
    for (final gate in [createGate, childGate, editGate, healthGate]) {
      gate?.finish();
    }
    await http.close(force: true);
  }

  Future<void> _handle(HttpRequest req) async {
    final path = req.uri.path.replaceFirst('/api/v1', '');
    final method = req.method;
    final body = latin1.decode(await req.expand((bytes) => bytes).toList());
    Future<void> reply(Object data, [int status = 200]) async {
      req.response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(data));
      await req.response.close();
    }

    if (method == 'GET') {
      if (path == '/health') {
        healthRequests++;
        await healthGate?.hold();
        await reply({}, offline ? 503 : 200);
        return;
      }
      if (path.endsWith('-preference')) {
        await reply([]);
        return;
      }
      if (path == '/category' || path == '/subcategory') {
        await reply({
          'items': [],
          'page': 1,
          'perPage': 50,
          'totalItems': 0,
          'totalPages': 0,
        });
        return;
      }
    }

    final contentType = req.headers.contentType;
    final boundary = contentType?.parameters['boundary'];
    final parts = <String, _Part>{};
    final files = <_Part>[];
    if (boundary != null) {
      for (final part in body.split('--$boundary')) {
        final match = RegExp(r'name="([^"]+)"(?:; filename="([^"]+)")?')
            .firstMatch(part);
        if (match != null) {
          parts[match[1]!] = (
            value: part.substring(
              part.indexOf('\r\n\r\n') + 4,
              part.length - 2,
            ),
            filename: match[2],
          );
          if (match[2] != null) files.add(parts[match[1]!]!);
        }
      }
    }
    if (method == 'PUT' && path == '/trail/form' ||
        method == 'POST' && path == '/trail/form/$_routeId') {
      final sent = (
        fields: {
          for (final entry in parts.entries)
            if (entry.value.filename == null)
              entry.key: utf8.decode(latin1.encode(entry.value.value)),
        },
        gpx: parts['gpx']?.value,
        path: path,
      );
      if (method == 'PUT') {
        create.add(sent);
      } else {
        edits.add(sent);
        if (sent.fields['id'] != _routeId) {
          unexpected.add('$method $path form id=${sent.fields['id']}');
          await reply({}, 400);
          return;
        }
      }
      route.addAll({
        'id': _routeId,
        'name': sent.fields['name'],
        'author': _actor,
        'location': sent.fields['location'],
        'public': sent.fields['public'] == 'true',
        'photos': photos[_routeId] ?? [],
        'created': _stamp,
        'updated': _stamp,
      });
      await (method == 'PUT' ? createGate : editGate)?.hold();
      await reply({
        ...route,
        if (method == 'POST') ...?editStats,
        if (method == 'POST') ...?replyGPX,
      });
      return;
    }
    if (method == 'PUT' && path == '/waypoint') {
      final fields = jsonDecode(body) as Map<String, dynamic>;
      final name = fields['name'];
      childWrites.add('PUT $name');
      await childGate?.hold();
      if (name == 'Ridge' && failRidge) {
        await reply({'message': 'Rejected before creating Ridge'}, 503);
        return;
      }
      final id = 'point${(children.length + 1).toString().padLeft(10, '0')}';
      children[id] = {
        ...fields,
        'id': id,
        'photos': photos[id] ?? [],
        'created': _stamp,
        'updated': _stamp,
      };
      beforeChildReply?.call(name as String);
      await reply(children[id]!);
      return;
    }
    if (path.startsWith('/waypoint/') &&
        (method == 'POST' || method == 'DELETE')) {
      final id = path.split('/').last;
      childWrites.add('$method $id');
      if (!children.containsKey(id)) {
        await reply({}, 404);
      } else if (method == 'DELETE') {
        if (failChildDelete) {
          await reply({}, 503);
          return;
        }
        children.remove(id);
        await reply({});
      } else {
        children[id]!.addAll(jsonDecode(body) as Map<String, dynamic>);
        await reply(children[id]!);
      }
      return;
    }
    if (method == 'PUT' && path == '/assets') {
      final target = parts['trail']?.value ?? parts['waypoint']!.value;
      if (target == _routeId && failRoutePhotos) {
        await reply({}, 503);
        return;
      }
      final result = <Map<String, String>>[];
      for (final part in files) {
        uploads.add((target: target, name: part.filename!, bytes: part.value));
        final id = 'asset${uploads.length.toString().padLeft(10, '0')}';
        (photos[target] ??= []).add(
          '/api/v1/files/assets/$id/${part.filename}',
        );
        result.add({
          'id': id,
          'collectionId': 'assets',
          'file': part.filename!,
        });
      }
      await reply(result);
      return;
    }
    if (method == 'DELETE' &&
        path.startsWith('/assets/') &&
        req.uri.queryParameters['trail'] == _routeId) {
      final id = req.uri.pathSegments.last;
      photoDeletes.add(id);
      photos[_routeId]?.removeWhere((photo) => photoAssetId(photo) == id);
      await reply({});
      return;
    }
    if (method == 'PATCH' && path == '/trail/$_routeId/thumbnail') {
      await reply({'acknowledged': true});
      return;
    }
    unexpected.add('$method $path');
    await reply({'message': 'unexpected request'}, 404);
  }
}

class _CaptureEditorTest {
  _CaptureEditorTest(this.editor, this.peer);
  final _PhotoEditor editor;
  final _CapturePeer peer;
  Store get store => editor.store;
  WidgetTester get tester => editor.tester;
  TrailEntity get row => store.box<TrailEntity>().getAll().single;
  TrailSync get sync => editor._container.read(trailSyncProvider.notifier);

  static Future<_CaptureEditorTest> start(
    WidgetTester tester,
    Store store,
    Directory directory, {
    bool withRoutePhoto = false,
    bool withRidge = false,
    bool ridgePhoto = false,
    bool draft = false,
    bool showGpx = true,
    bool public = true,
    List<Tag> tags = const [],
    Locale locale = const Locale('en'),
    Trail Function(Trail)? editorSnapshot,
    double? scenicDistance = 0,
    DateTime Function()? photoClock,
  }) async {
    final peer = (await tester.runAsync(
      () async =>
          _CapturePeer(await HttpServer.bind(InternetAddress.loopbackIPv4, 0)),
    ))!;
    final editor = _PhotoEditor(tester, store, directory);
    addTearDown(() => tester.runAsync(peer.close));
    await editor.mount(
      capturePeer: peer,
      photoClock: photoClock,
      locale: locale,
      readTrail: () {
        final trail = store
            .box<TrailEntity>()
            .getAll()
            .singleWhere(
              (row) =>
                  row.localId == _captureKey && row.owner == _captureAccount,
            )
            .toModel(includeGpx: showGpx);
        return editorSnapshot?.call(trail) ?? trail;
      },
    );
    final fixture = _CaptureEditorTest(editor, peer);
    fixture.seed(
      withRoutePhoto: withRoutePhoto,
      withRidge: withRidge,
      ridgePhoto: ridgePhoto,
      draft: draft,
      public: public,
      tags: tags,
      scenicDistance: scenicDistance,
    );
    return fixture;
  }

  void seed({
    required bool withRoutePhoto,
    required bool withRidge,
    required bool ridgePhoto,
    required bool draft,
    required bool public,
    required List<Tag> tags,
    required double? scenicDistance,
  }) {
    final now = DateTime.parse(_stamp);
    List<String> pick(String dir) {
      final dest = File('$dir/B.png')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(_png);
      editor._cacheThumbnail(FileImage(dest));
      return [dest.path];
    }

    saveNewLocalTrail(
      store,
      trail: Trail(
        id: '',
        name: 'Recorded route',
        location: 'Bern',
        public: public,
        created: now,
        updated: now,
        lat: 46,
        lon: 7,
        maxLat: 46.1,
        maxLon: 7.1,
        minLat: 46,
        minLon: 7,
        duration: 340,
        movingDuration: 300,
        distance: 314,
        elevationGain: 42,
        elevationLoss: 17,
        expand: TrailExpand(
          gpxData: _oldTrack,
          tags: tags,
          waypointsViaTrail: [
            Waypoint(
              id: '',
              localKey: _scenicKey,
              author: _actor,
              name: 'Scenic bend',
              lat: 46,
              lon: 7,
              distanceFromStart: scenicDistance,
              created: now,
              updated: now,
            ),
            if (withRidge)
              Waypoint(
                id: '',
                localKey: _ridgeKey,
                author: _actor,
                name: 'Ridge',
                lat: 46.1,
                lon: 7.1,
                created: now,
                updated: now,
              ),
          ],
        ),
      ),
      ownerAccountId: _captureAccount,
      authorActorId: _actor,
      localId: _captureKey,
      trailLocalPhotos: withRoutePhoto
          ? pick(
              unsyncedTrailPhotoDir(
                editor._docs.path,
                _captureAccount,
                _captureKey,
              ),
            )
          : [],
      waypointLocalPhotosByKey: ridgePhoto
          ? {
              _ridgeKey: pick(
                unsyncedWaypointPhotoDir(
                  editor._docs.path,
                  _captureAccount,
                  _captureKey,
                  _ridgeKey,
                ),
              ),
            }
          : {},
      asDraft: draft,
    );
  }

  Future<void> duringDrain(
    _HeldResponse gate,
    Future<void> Function() edit,
  ) async {
    Future<void>? draining;
    try {
      await tester.runAsync(() async {
        draining = sync.drainIfOnline();
        await editor._until(
          () => gate.arrived.isCompleted,
          'capture request held',
        );
      });
      expect(gate.arrived.isCompleted, isTrue);
      await edit();
    } finally {
      await tester.runAsync(() async {
        gate.finish();
        await draining;
      });
    }
  }

  Future<void> changeTrack() async {
    final l10n = AppLocalizations.of(tester.element(editor.saveButton))!;
    await tester.tap(find.byTooltip(l10n.edit_route));
    await editor.frames();
    await tester.tap(find.text('Use planned geometry'));
    await editor.frames();
  }

  List<WaypointCard> get cards =>
      tester.widgetList<WaypointCard>(find.byType(WaypointCard)).toList();

  Future<void> removePoint(String name) async {
    cards.singleWhere((card) => card.waypoint.name == name).onDelete!();
    await editor.frames();
  }

  Future<void> appendPointPhoto(String name) async {
    cards.singleWhere((card) => card.waypoint.name == name).onEdit!();
    await editor.frames();
    await tester.tap(find.text('Append waypoint photo'));
    await editor.frames();
  }

  Future<void> removeLastPointPhoto(String name) async {
    cards.singleWhere((card) => card.waypoint.name == name).onEdit!();
    await editor.frames();
    await tester.tap(find.text('Remove last waypoint photo'));
    await editor.frames();
  }

  Future<void> close() async {
    await editor.close();
    expect(peer.unexpected, isEmpty);
  }
}

void _captureTests(Store Function() store, Directory Function() directory) {
  testWidgets(
    'Task 3b: a real-looking child ID with no capture proof cannot authorize a DELETE',
    (tester) async {
      final h = await _CaptureEditorTest.start(
        tester,
        store(),
        directory(),
        withRidge: true,
        editorSnapshot: (trail) => trail.copyWith(
          expand: trail.expand!.copyWith(
            waypointsViaTrail: [
              ...trail.expand!.waypointsViaTrail!,
              trail.expand!.waypointsViaTrail!.first.copyWith(
                id: 'outside00000001',
                localKey: null,
                name: 'Unbound point',
              ),
            ],
          ),
        ),
      );
      try {
        h.peer.failRidge = true;
        await tester.runAsync(h.sync.drainIfOnline);
        await h.editor.open();
        await h.removePoint('Unbound point');
        h.editor.form.fields['name']!.didChange('Unproven child');
        await h.editor.save(ToastType.error, clean: false);
        expect(h.editor.lastToast?.text, contains('Nothing was saved'));
        expect(h.peer.edits, isEmpty);
        expect(h.peer.childWrites, ['PUT Scenic bend', 'PUT Ridge']);
      } finally {
        await h.close();
      }
    },
  );

  testWidgets(
    'Task 3b: a FAILED partial capture refuses a changed pending photo but accepts route metadata',
    (tester) async {
      final h = await _CaptureEditorTest.start(
        tester,
        store(),
        directory(),
        withRidge: true,
        ridgePhoto: true,
      );
      h.store.box<TrailEntity>().put(h.row..syncAttempts = 3);
      try {
        h.peer.failRidge = true;
        await tester.runAsync(h.sync.drainIfOnline);
        final savedRow = h.row;
        final savedPending = savedRow.waypoints.last;
        expect(savedRow.syncState, TrailSyncState.failed);
        final pendingPhoto = resolveStoredPhotoPath(
          savedPending.localPhotos.single,
        );
        await h.editor.open();
        await h.appendPointPhoto('Ridge');
        h.editor.form.fields['name']!.didChange('Still pending');
        await h.editor.save(ToastType.error, clean: false);
        expect(
          h.editor.lastToast?.text,
          contains('Discard these unsaved edits'),
        );
        expect(h.peer.edits, isEmpty);
        expect(File(pendingPhoto).readAsBytesSync(), _png);
        await h.removePoint('Ridge');
        await h.editor.save(ToastType.error, clean: false);
        expect(
          h.editor.lastToast?.text,
          contains('Discard these unsaved edits'),
        );
        expect(h.cards.map((card) => card.waypoint.name), ['Scenic bend']);
        expect(h.peer.edits, isEmpty);
        expect(h.editor.form.fields['name']!.value, 'Still pending');
        await tester.binding.handlePopRoute();
        await h.editor.frames();
        final dialog = find.byType(AlertDialog);
        expect(
          (tester.widget<AlertDialog>(dialog).content as Text).data,
          'Discard unsaved changes?',
        );
        await tester.tap(
          find.descendant(of: dialog, matching: find.text('Discard')),
        );
        await h.editor.frames();
        expect(find.byType(TrailCreateScreen), findsNothing);
        expect(h.row.obxId, savedRow.obxId);
        expect(h.row.id, savedRow.id);
        expect(h.row.name, savedRow.name);
        expect(h.row.syncState, TrailSyncState.failed);
        expect(h.row.waypoints.last.obxId, savedPending.obxId);
        expect(h.row.waypoints.last.id, savedPending.id);
        expect(h.row.waypoints.last.localKey, savedPending.localKey);
        expect(h.row.waypoints.last.localPhotos, savedPending.localPhotos);
        expect(File(pendingPhoto).readAsBytesSync(), _png);
        expect(h.editor.c.readAsBytesSync(), _png);
        expect(h.peer.edits, isEmpty);
        await h.editor.open();
        h.editor.form.fields['name']!.didChange('New title on FAILED');
        h.editor.form.fields['public']!.didChange(false);
        await h.editor.save(ToastType.success);
        expect(h.row.syncState, TrailSyncState.failed);
        expect(h.row.name, 'New title on FAILED');
        expect(h.row.public, isFalse);
        expect(h.peer.childWrites, ['PUT Scenic bend', 'PUT Ridge']);
      } finally {
        await h.close();
      }
    },
  );

  testWidgets('Task 3a: retirement cleanup still owns the old claim', (
    tester,
  ) async {
    final h = await _CaptureEditorTest.start(tester, store(), directory());
    final cleanup = _HeldResponse();
    try {
      await h.editor.open();
      h.editor._paths.beforeDocuments = () async {
        if (h.store.box<TrailEntity>().getAll().isNotEmpty) return;
        h.editor._paths.beforeDocuments = null;
        await cleanup.hold();
      };
      h.editor.form.fields['name']!.didChange('Save after cleanup');
      await h.duringDrain(cleanup, () async {
        expect(h.store.box<TrailEntity>().getAll(), isEmpty);
        await h.editor.save(ToastType.error, clean: false);
        expect(h.editor.lastToast?.text, contains('being uploaded'));
        expect(h.peer.edits, isEmpty);
      });
      await h.editor.save(ToastType.success);
      expect(h.peer.edits.single.fields['name'], 'Save after cleanup');
    } finally {
      await h.close();
    }
  });

  testWidgets(
    'Task 3a: a different capture under a held PUT does not block this Save',
    (tester) async {
      final h = await _CaptureEditorTest.start(
        tester,
        store(),
        directory(),
        draft: true,
      );
      final create = h.peer.createGate = _HeldResponse();
      final ownRowId = h.row.obxId;
      saveNewLocalTrail(
        h.store,
        trail: Trail.empty().copyWith(name: 'Other capture'),
        ownerAccountId: _captureAccount,
        authorActorId: _actor,
        localId: 'local-89-1',
        trailLocalPhotos: const [],
        waypointLocalPhotosByKey: const {},
      );
      try {
        await h.editor.open();
        await h.duringDrain(create, () async {
          h.editor.form.fields['name']!.didChange('My own draft');
          await h.editor.save(ToastType.success);
          expect(
            h.store.box<TrailEntity>().get(ownRowId)?.name,
            'My own draft',
          );
          h.peer.offline = true; // no second admission after the held one.
        });
        expect(h.peer.create.single.fields['name'], 'Other capture');
      } finally {
        await h.close();
      }
    },
  );

  testWidgets(
    'Task 3a: a stamp and retirement during preparation cannot silently turn this click into a POST',
    (tester) async {
      final h = await _CaptureEditorTest.start(tester, store(), directory());
      final waitForDocuments = _HeldResponse();
      try {
        await h.editor.open();
        await h.editor.pick([h.editor.c]);
        h.editor.form.fields['name']!.didChange('Retry after retirement');
        h.editor._paths.beforeDocuments = () async {
          h.editor._paths.beforeDocuments = null;
          await waitForDocuments.hold();
        };
        await h.editor.save(
          ToastType.error,
          clean: false,
          during: () async {
            try {
              await h.editor._until(
                () => waitForDocuments.arrived.isCompleted,
                'photo preparation held',
              );
              await h.sync.drainIfOnline();
            } finally {
              waitForDocuments.finish();
            }
          },
        );
        expect(h.editor.lastToast?.text, contains('Nothing was saved'));
        expect(h.store.box<TrailEntity>().getAll(), isEmpty);
        expect(h.peer.edits, isEmpty);
        final dir = Directory(
          unsyncedTrailPhotoDir(
            h.editor._docs.path,
            _captureAccount,
            _captureKey,
          ),
        );
        if (dir.existsSync()) {
          expect(dir.listSync(recursive: true).whereType<File>(), isEmpty);
        }
        await h.editor.save(ToastType.success);
        expect(h.peer.edits.single.fields['name'], 'Retry after retirement');
        expect(h.peer.uploads.map((p) => p.name), ['C.png']);
        expect(h.peer.childWrites, ['PUT Scenic bend']);
      } finally {
        await h.close();
      }
    },
  );

  testWidgets(
    'Task 3b: removing a possibly consumed pick does not guess an Asset or POST partial metadata',
    (tester) async {
      final h = await _CaptureEditorTest.start(
        tester,
        store(),
        directory(),
        withRoutePhoto: true,
      );
      final old = resolveStoredPhotoPath(h.row.localPhotos.single);
      try {
        await h.editor.open();
        await h.editor.remove(old);
        h.editor.form.fields['name']!.didChange('Unsaved photo removal');
        await tester.runAsync(h.sync.drainIfOnline);
        expect(h.peer.uploads, hasLength(1));
        await h.editor.save(ToastType.error, clean: false);
        expect(h.editor.lastToast?.text, contains('Nothing was saved'));
        expect(h.peer.edits, isEmpty);
        expect(h.peer.photos[_routeId], hasLength(1));
      } finally {
        await h.close();
      }
    },
  );

  testWidgets(
    'Task 3c: a replacement row with the same owner and IDs is not reconciled',
    (tester) async {
      final h = await _CaptureEditorTest.start(
        tester,
        store(),
        directory(),
        withRidge: true,
      );
      try {
        h.peer.failRidge = true;
        await tester.runAsync(h.sync.drainIfOnline);
        await h.editor.open();
        await h.changeTrack();
        final post = h.peer.editGate = _HeldResponse();
        final oldRowId = h.row.obxId;
        await h.editor.save(
          ToastType.error,
          during: () async {
            try {
              await h.editor._until(
                () => post.arrived.isCompleted,
                'edit POST held',
              );
              final box = h.store.box<TrailEntity>();
              final replacement = h.row;
              box.remove(replacement.obxId);
              replacement
                ..obxId = 0
                ..name = 'Other physical row';
              box.put(replacement);
            } finally {
              post.finish();
            }
          },
        );
        expect(
          h.editor.lastToast?.text,
          contains('Check the route on the server'),
        );
        expect(h.row.obxId, isNot(oldRowId));
        expect(h.row.name, 'Other physical row');
        expect(h.row.gpxData, _oldTrack);
        expect(h.peer.edits.single.gpx, contains('47.1'));
      } finally {
        await h.close();
      }
    },
  );

  testWidgets('Task 3a: held recorded PUT refuses the whole mixed draft', (
    tester,
  ) async {
    final h = await _CaptureEditorTest.start(
      tester,
      store(),
      directory(),
      withRoutePhoto: true,
    );
    final gate = h.peer.createGate = _HeldResponse();
    final oldBytes = resolveStoredPhotoPath(h.row.localPhotos.single);
    try {
      await h.editor.open();
      await h.duringDrain(gate, () async {
        h.editor.form.fields['name']!.didChange('Renamed route');
        h.editor.form.fields['public']!.didChange(false);
        await h.changeTrack();
        await h.removePoint('Scenic bend');
        await h.editor.remove(oldBytes);
        await h.editor.pick([h.editor.c]);
        await h.editor.save(ToastType.error, clean: false);
        expect(h.editor.lastToast?.text, contains('Nothing was saved'));
        expect(h.editor.form.fields['name']?.value, 'Renamed route');
        expect(h.editor.form.fields['public']?.value, isFalse);
        expect(h.cards, isEmpty);
        expect(h.row.name, 'Recorded route');
        expect(h.row.public, isTrue);
        expect(h.row.gpxData, _oldTrack);
        expect(h.row.waypoints.single.localKey, _scenicKey);
        expect(resolveStoredPhotoPath(h.row.localPhotos.single), oldBytes);
        expect(File(oldBytes).readAsBytesSync(), _png);
        expect(h.peer.edits, isEmpty);
      });
      expect(h.peer.route['name'], 'Recorded route');
      expect(h.peer.route['public'], isTrue);
      expect(h.peer.childWrites, ['PUT Scenic bend']);
      expect(h.peer.edits, isEmpty);
      expect(h.store.box<TrailEntity>().getAll(), isEmpty);
      expect(h.editor.form.isDirty, isTrue);
    } finally {
      await h.close();
    }
  });

  for (final refusedFirst in [false, true]) {
    testWidgets(
      'Task 3b: same dirty editor deletes the confirmed Scenic bend after retirement (refused first: $refusedFirst)',
      (tester) async {
        final h = await _CaptureEditorTest.start(
          tester,
          store(),
          directory(),
          withRidge: true,
        );
        final gate = h.peer.createGate = _HeldResponse();
        try {
          await h.editor.open();
          final originalEditor = h.editor.state;
          await h.duringDrain(gate, () async {
            h.editor.form.fields['name']!.didChange('Private route');
            h.editor.form.fields['public']!.didChange(false);
            await h.removePoint('Scenic bend');
            if (refusedFirst) {
              await h.editor.save(ToastType.error, clean: false);
              expect(h.peer.edits, isEmpty);
            }
          });
          expect(h.store.box<TrailEntity>().getAll(), isEmpty);
          expect(h.editor.state, same(originalEditor));
          expect(h.peer.children.keys, [_scenicId, _ridgeId]);
          await h.editor.save(ToastType.success);
          expect(h.peer.edits.single.fields['id'], _routeId);
          expect(h.peer.route['public'], isFalse);
          expect(h.peer.create, hasLength(1));
          expect(h.peer.childWrites, [
            'PUT Scenic bend',
            'PUT Ridge',
            'DELETE $_scenicId',
          ]);
          expect(h.peer.children.keys, [_ridgeId]);
          expect(h.cards.single.waypoint.id, _ridgeId);
        } finally {
          await h.close();
        }
      },
    );
  }

  testWidgets(
    'Task 3b: an idle stamped edit leases the exact partial row and leaves Ridge to Retry',
    (tester) async {
      final h = await _CaptureEditorTest.start(
        tester,
        store(),
        directory(),
        withRidge: true,
        ridgePhoto: true,
      );
      try {
        h.peer.failRidge = true;
        await tester.runAsync(h.sync.drainIfOnline);
        expect(h.peer.childWrites, ['PUT Scenic bend', 'PUT Ridge']);
        expect(h.row.id, _routeId);
        final ridgePath = resolveStoredPhotoPath(
          h.row.waypoints.last.localPhotos.single,
        );
        expect(h.row.waypoints.last.localKey, _ridgeKey);
        await h.editor.open();
        h.editor.form.fields['name']!.didChange('New title');
        h.editor.form.fields['public']!.didChange(false);
        final post = h.peer.editGate = _HeldResponse();
        late List<String> writesDuringSave;
        await h.editor.save(
          ToastType.success,
          during: () async {
            try {
              await h.editor._until(
                () => post.arrived.isCompleted,
                'edit POST held',
              );
              h.peer.failRidge = false;
              // An ordinary due pass skips the lease. Only an actual
              // manual tap is kept for release (covered by the review cases).
              final backoff = h.row.syncNextAttemptAt;
              h.store.box<TrailEntity>().put(
                h.row..syncNextAttemptAt = DateTime.utc(2000),
              );
              await h.sync.drainIfOnline();
              h.store.box<TrailEntity>().put(
                h.row..syncNextAttemptAt = backoff,
              );
              writesDuringSave = List.of(h.peer.childWrites);
            } finally {
              post.finish();
            }
          },
        );
        h.peer.editGate = null;
        expect(writesDuringSave, ['PUT Scenic bend', 'PUT Ridge']);
        expect(h.row.name, 'New title');
        expect(h.row.public, isFalse);
        expect(h.cards.map((p) => p.waypoint.name), ['Scenic bend', 'Ridge']);
        expect(h.cards.last.waypoint.localPhotos, [ridgePath]);
        expect(
          resolveStoredPhotoPath(h.row.waypoints.last.localPhotos.single),
          ridgePath,
        );
        expect(File(ridgePath).readAsBytesSync(), _png);
        await h.removePoint('Ridge');
        h.editor.form.fields['name']!.didChange('Still dirty');
        await h.editor.save(ToastType.error, clean: false);
        expect(
          h.editor.lastToast?.text,
          contains('Discard these unsaved edits'),
        );
        expect(find.byType(TrailCreateScreen), findsOneWidget);
        expect(h.editor.form.fields['name']!.value, 'Still dirty');
        expect(h.peer.edits, hasLength(1));
        expect(File(ridgePath).existsSync(), isTrue);
        await tester.runAsync(() => h.sync.retry(_captureKey));
        expect(h.peer.create, hasLength(1));
        expect(h.peer.childWrites, [
          'PUT Scenic bend',
          'PUT Ridge',
          'PUT Ridge',
        ]);
        expect(h.peer.uploads.single.target, _ridgeId);
        expect(h.peer.children.keys, [_scenicId, _ridgeId]);
        await h.editor.save(ToastType.success);
        expect(h.peer.edits.last.fields['name'], 'Still dirty');
        expect(h.peer.childWrites.last, 'DELETE $_ridgeId');
        expect(h.peer.children.keys, [_scenicId]);
      } finally {
        await h.close();
      }
    },
  );

  testWidgets(
    'Task 3c: reopen a partial capture and rename without reverting its accepted track',
    (tester) async {
      final h = await _CaptureEditorTest.start(
        tester,
        store(),
        directory(),
        withRidge: true,
      );
      try {
        h.peer.failRidge = true;
        await tester.runAsync(h.sync.drainIfOnline);
        final ridge = h.row.waypoints.last;
        await h.editor.open();
        await h.changeTrack();
        h.peer.editStats = {
          'distance': 1234.0,
          'elevation_gain': 67.0,
          'elevation_loss': 23.0,
          'duration': 499.0,
        };
        await h.editor.save(ToastType.success);
        final accepted = h.peer.edits.single.gpx!;
        expect(accepted, isNot(_oldTrack));
        expect(accepted, contains('47.1'));
        expect(h.row.gpxData, accepted);
        expect(h.row.distance, 1234);
        expect(h.row.elevationGain, 67);
        expect(h.row.elevationLoss, 23);
        expect(h.row.duration, 499);
        expect(h.row.movingDuration, 0);
        expect(h.row.lat, closeTo(47.05, 0.00001));
        expect(h.row.lon, closeTo(8.1, 0.00001));
        expect(h.row.minLat, 47);
        expect(h.row.maxLat, 47.1);
        expect(h.row.minLon, 8);
        expect(h.row.maxLon, 8.2);
        expect(h.row.waypoints.last.obxId, ridge.obxId);
        expect(h.row.waypoints.last.id, ridge.id);
        await h.editor.leave();
        h.peer.editStats = null;
        await h.editor.open();
        h.editor.form.fields['name']!.didChange('Just the name');
        await h.editor.save(ToastType.success);
        expect(h.peer.edits.last.gpx, accepted);
        expect(h.peer.edits.last.fields, containsPair('distance', '1234.0'));
        expect(
          h.peer.edits.last.fields,
          containsPair('moving_duration', '0.0'),
        );
        expect(h.peer.childWrites, ['PUT Scenic bend', 'PUT Ridge']);
      } finally {
        await h.close();
      }
    },
  );

  testWidgets('Task 3a: an active stamped capture refuses in German', (
    tester,
  ) async {
    final h = await _CaptureEditorTest.start(
      tester,
      store(),
      directory(),
      locale: const Locale('de'),
    );
    final child = h.peer.childGate = _HeldResponse();
    try {
      await h.editor.open();
      await h.duringDrain(child, () async {
        expect(h.row.id, _routeId);
        h.editor.form.fields['public']!.didChange(false);
        await h.editor.save(ToastType.error, clean: false);
        expect(h.editor.lastToast?.text, contains('Nichts wurde gespeichert'));
        expect(h.editor.lastToast?.text, contains('hochgeladen'));
        expect(h.row.public, isTrue);
        expect(h.peer.edits, isEmpty);
      });
    } finally {
      await h.close();
    }
  });

  testWidgets(
    'Task 3a: an old epoch still holds the physical capture for the renewed account',
    (tester) async {
      final h = await _CaptureEditorTest.start(tester, store(), directory());
      final create = h.peer.createGate = _HeldResponse();
      try {
        await h.duringDrain(create, () async {
          h.editor._container.read(apiProvider.notifier).renewSession();
          await h.editor.open();
          h.editor.form.fields['name']!.didChange('Renewed draft');
          await h.editor.save(ToastType.error, clean: false);
          expect(h.editor.lastToast?.text, contains('being uploaded'));
          expect(h.row.name, 'Recorded route');
          expect(h.peer.edits, isEmpty);
        });
        expect(
          h.row.id,
          _routeId,
          reason: 'Old claim can still stamp its accepted PUT',
        );
        expect(h.row.name, 'Recorded route');
      } finally {
        await h.close();
      }
    },
  );

  testWidgets(
    'Task 3a: admission during photo preparation refuses and cleans only staged copies',
    (tester) async {
      final h = await _CaptureEditorTest.start(
        tester,
        store(),
        directory(),
        withRoutePhoto: true,
      );
      final create = h.peer.createGate = _HeldResponse();
      final waitForDocuments = _HeldResponse();
      final before = resolveStoredPhotoPath(h.row.localPhotos.single);
      Future<void>? draining;
      try {
        await h.editor.open();
        await h.editor.remove(before);
        await h.editor.pick([h.editor.c]);
        h.editor.form.fields['name']!.didChange('Late edit');
        h.editor._paths.beforeDocuments = () async {
          h.editor._paths.beforeDocuments = null;
          await waitForDocuments.hold();
        };
        await h.editor.save(
          ToastType.error,
          clean: false,
          during: () async {
            try {
              await h.editor._until(
                () => waitForDocuments.arrived.isCompleted,
                'photo preparation held',
              );
              draining = h.sync.drainIfOnline();
              await h.editor._until(
                () => create.arrived.isCompleted,
                'drain admitted during prep',
              );
            } finally {
              waitForDocuments.finish();
            }
          },
        );
        final dir = unsyncedTrailPhotoDir(
          h.editor._docs.path,
          _captureAccount,
          _captureKey,
        );
        expect(
          Directory(dir)
              .listSync(recursive: true)
              .whereType<File>()
              .map((f) => f.path),
          [before],
        );
        expect(File(before).readAsBytesSync(), _png);
        expect(h.editor.c.readAsBytesSync(), _png);
        expect(h.row.name, 'Recorded route');
        expect(h.peer.edits, isEmpty);
      } finally {
        await tester.runAsync(() async {
          create.finish();
          await draining;
        });
        await h.close();
      }
    },
  );

  testWidgets('Task 3a: a vanished picker source says nothing was saved', (
    tester,
  ) async {
    final h = await _CaptureEditorTest.start(
      tester,
      store(),
      directory(),
      withRoutePhoto: true,
    );
    final before = resolveStoredPhotoPath(h.row.localPhotos.single);
    h.peer.offline = true;
    try {
      await h.editor.open();
      await h.editor.remove(before);
      await h.editor.pick([h.editor.c]);
      h.editor.c.deleteSync();
      h.editor.form.fields['name']!.didChange('Should remain a draft');
      await h.editor.save(ToastType.error, clean: false);
      expect(h.editor.lastToast?.text, contains('Nothing was saved'));
      expect(h.row.name, 'Recorded route');
      expect(resolveStoredPhotoPath(h.row.localPhotos.single), before);
      expect(File(before).readAsBytesSync(), _png);
    } finally {
      await h.close();
    }
  });

  testWidgets(
    'Task 3a: pre-stamp same-name route replacement and existing child append still drain',
    (tester) async {
      const tagA = Tag(id: 'tag000000000001', name: 'Forest');
      const tagB = Tag(id: 'tag000000000002', name: 'Path');
      final h = await _CaptureEditorTest.start(
        tester,
        store(),
        directory(),
        withRoutePhoto: true,
        tags: [tagA, tagB],
      );
      final create = h.peer.createGate = _HeldResponse();
      final old = resolveStoredPhotoPath(h.row.localPhotos.single);
      final replacement = [..._png, 1];
      h.editor.b.writeAsBytesSync(replacement);
      try {
        await h.editor.open();
        await h.duringDrain(create, () async {
          h.editor.form.fields['description']!.didChange('<p><br></p>');
          h.editor.form.fields['tags']!.didChange([tagB, tagA]);
          await h.editor.remove(old);
          await h.editor.pick([h.editor.b]);
          await h.appendPointPhoto('Scenic bend');
          await h.editor.save(ToastType.success);
          expect(
            h.row.localPhotos.map(resolveStoredPhotoPath),
            isNot(contains(old)),
          );
          expect(File(old).readAsBytesSync(), _png);
          expect(h.peer.edits, isEmpty);
        });
        expect(h.peer.uploads, [
          (target: _routeId, name: 'B.png', bytes: latin1.decode(replacement)),
          (target: _scenicId, name: 'C.png', bytes: latin1.decode(_png)),
        ]);
        expect(h.peer.childWrites, ['PUT Scenic bend']);
        expect(h.store.box<TrailEntity>().getAll(), isEmpty);
      } finally {
        await h.close();
      }
    },
  );

  testWidgets('Task 3a: a late route append is read after the metadata stamp', (
    tester,
  ) async {
    final h = await _CaptureEditorTest.start(
      tester,
      store(),
      directory(),
      withRoutePhoto: true,
    );
    final create = h.peer.createGate = _HeldResponse();
    try {
      await h.editor.open();
      await h.duringDrain(create, () async {
        await h.editor.pick([h.editor.c]);
        await h.editor.save(ToastType.success);
        expect(h.row.localPhotos, hasLength(2));
        expect(h.peer.edits, isEmpty);
      });
      expect(h.peer.uploads.map((upload) => upload.name), ['B.png', 'C.png']);
      expect(h.peer.create, hasLength(1));
      expect(h.store.box<TrailEntity>().getAll(), isEmpty);
    } finally {
      await h.close();
    }
  });

  for (final initial in [
    TrailSyncState.draft,
    TrailSyncState.uploading,
    TrailSyncState.pending,
  ]) {
    testWidgets(
      'Task 3a: $initial without an exact drain claim is ordinarily editable',
      (tester) async {
        final h = await _CaptureEditorTest.start(
          tester,
          store(),
          directory(),
          draft: initial == TrailSyncState.draft,
          public: false,
        );
        h.peer.offline = true;
        final health = initial == TrailSyncState.pending
            ? h.peer.healthGate = _HeldResponse()
            : null;
        h.store.box<TrailEntity>().put(h.row..syncState = initial);
        h.store.box<SettingsEntity>().put(
          SettingsEntity.fromModel(
            const Settings(
              id: 'settings0000001',
              privacy: SettingsPrivacy(
                account: 'public',
                trails: 'public',
                lists: 'public',
              ),
            ),
          ),
        );
        Future<void> save() async {
          expect(
            h.editor.form.fields['public']!.value,
            initial == TrailSyncState.draft,
          );
          h.editor.form.fields['name']!.didChange('Saved before admission');
          await h.editor.save(ToastType.success);
          expect(h.row.name, 'Saved before admission');
          expect(h.row.public, initial == TrailSyncState.draft);
          expect(h.peer.create, isEmpty);
        }

        try {
          await h.editor.open();
          if (health == null) {
            await save();
          } else {
            await h.duringDrain(health, () async {
              await save();
              h.peer.healthGate = null;
            });
          }
        } finally {
          await h.close();
        }
      },
    );
  }

  for (final changeAccount in [false, true]) {
    testWidgets(
      'Task 3b: a ${changeAccount ? 'rebound owner' : 'renewed session'} cannot adopt an old write',
      (tester) async {
        final h = await _CaptureEditorTest.start(
          tester,
          store(),
          directory(),
          withRidge: true,
        );
        try {
          h.peer.failRidge = true;
          await tester.runAsync(h.sync.drainIfOnline);
          await h.editor.open();
          h.editor.form.fields['name']!.didChange('May have reached server');
          final post = h.peer.editGate = _HeldResponse();
          await h.editor.save(
            ToastType.error,
            clean: false,
            during: () async {
              try {
                await h.editor._until(
                  () => post.arrived.isCompleted,
                  'edit POST held',
                );
                if (changeAccount) {
                  h.store.box<UserEntity>().removeAll();
                } else {
                  h.editor._container.read(apiProvider.notifier).renewSession();
                }
              } finally {
                post.finish();
              }
            },
          );
          expect(
            h.editor.lastToast?.text,
            contains('Check the route on the server'),
          );
          expect(h.row.name, 'Recorded route');
          expect(h.peer.route['name'], 'May have reached server');
          expect(h.peer.childWrites, ['PUT Scenic bend', 'PUT Ridge']);
          await h.editor.save(ToastType.error, clean: false);
          expect(h.peer.edits, hasLength(1));
        } finally {
          await h.close();
        }
      },
    );
  }

  testWidgets(
    'Task 3c: no posted or returned GPX must keep the owned track and bounds',
    (tester) async {
      final h = await _CaptureEditorTest.start(
        tester,
        store(),
        directory(),
        withRidge: true,
        showGpx: false,
      );
      try {
        h.peer.failRidge = true;
        await tester.runAsync(h.sync.drainIfOnline);
        await h.editor.open();
        h.editor.form.fields['name']!.didChange('Rename without attachment');
        await h.editor.save(ToastType.success);
        expect(h.peer.edits.single.gpx, isNull);
        expect(h.row.gpxData, _oldTrack);
        expect(h.row.maxLat, 46.1);
        expect(h.row.maxLon, 7.1);
        expect(h.row.movingDuration, 300);
      } finally {
        await h.close();
      }
    },
  );

  testWidgets(
    'Task 3c: explicitly returned track, bounds and nullable moving time win',
    (tester) async {
      final h = await _CaptureEditorTest.start(
        tester,
        store(),
        directory(),
        withRidge: true,
        showGpx: false,
      );
      try {
        h.peer.failRidge = true;
        await tester.runAsync(h.sync.drainIfOnline);
        h.peer.replyGPX = {
          'expand': {'gpx_data': _newTrack},
          'moving_duration': null,
          'min_lat': 46.99,
        };
        await h.editor.open();
        h.editor.form.fields['name']!.didChange('Accepted returned GPX');
        await h.editor.save(ToastType.success);
        expect(h.peer.edits.single.gpx, isNull);
        expect(h.row.gpxData, _newTrack);
        expect(h.row.minLat, 46.99);
        expect(h.row.maxLat, 47.1);
        expect(h.row.minLon, 8);
        expect(h.row.maxLon, 8.2);
        expect(h.row.movingDuration, isNull);
      } finally {
        await h.close();
      }
    },
  );
}
