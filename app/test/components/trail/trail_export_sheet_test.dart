import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:wanderer/components/trail/trail_export_sheet.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/category.dart';
import 'package:wanderer/models/summit_log.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/trail/category_provider.dart';

const _gpx =
    '<gpx version="1.1" creator="x" xmlns="http://www.topografix.com/GPX/1/1">'
    '<trk><trkseg><trkpt lat="1" lon="2"/><trkpt lat="3" lon="4"/></trkseg>'
    '</trk></gpx>';

class _Server implements HttpClientAdapter {
  bool photosFail = false;
  final List<String> paths = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    paths.add(path);
    if (path.contains('/files/')) {
      return photosFail
          ? ResponseBody.fromString('', 500)
          : ResponseBody.fromBytes(utf8.encode('bytes of $path'), 200);
    }
    return ResponseBody.fromString(
      jsonEncode({
        'items': [
          SummitLog(
            id: 's',
            collectionId: '',
            collectionName: '',
            date: '2026-08-08 00:00:00.000Z',
            text: '<p>Wind, rain</p>',
            created: DateTime(2026),
            updated: DateTime(2026),
          ).toJson()..remove('expand'),
        ],
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _StubApi extends Api {
  _StubApi(this._dio);
  final Dio _dio;

  @override
  Dio build() => _dio;
}

class _SignedIn extends Auth {
  @override
  Future<UserEntity?> build() async => UserEntity(
    id: 'user',
    collectionId: '',
    collectionName: 'users',
    actorId: 'me',
    username: 'me',
    preferredUsername: 'me',
    email: 'me@example.com',
    iri: '',
    serverUrl: 'http://localhost',
    created: DateTime(2026),
    updated: DateTime(2026),
  );
}

class _Online extends OnlineStatus {
  _Online(this._online);
  final bool _online;

  @override
  bool build() => _online;
}

class _Categories extends CategoryNotifier {
  @override
  Future<List<Category>> build() async => const [
    Category(id: 'c', name: 'Hiking'),
  ];
}

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;

  @override
  Future<String?> getTemporaryPath() async => path;
}

void main() {
  late Directory temp;
  late _Server server;

  /// What the last export contained: its name, and its text or entries.
  late String? name;
  late String? text;
  late Map<String, String> entries;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('export_test');
    PathProviderPlatform.instance = _Paths(temp.path);
    server = _Server();
    debugExportPhotoBuilder = Text.new;
    name = text = null;
    entries = {};
    debugSaveExport = debugShareExport = (export, _) async {
      name = export.name;
      final bytes = export.file.readAsBytesSync();
      if (export.name.endsWith('.zip')) {
        entries = {
          for (final file in ZipDecoder().decodeBytes(bytes))
            file.name: utf8.decode(file.content),
        };
      } else {
        text = utf8.decode(bytes);
      }
      return true;
    };
  });
  tearDown(() {
    debugSaveExport = debugShareExport = null;
    debugExportPhotoBuilder = null;
    temp.deleteSync(recursive: true);
  });

  final trail = Trail.mock().copyWith(
    id: 't',
    collectionId: 'trails',
    name: 'Lake: Loop',
    category: 'c',
    location: 'Banff',
    gpx: 'track.gpx',
    photos: ['a.jpg', 'b.jpg', 'c.mp4'],
    localPhotos: const [],
    syncState: TrailSyncState.synced,
    expand: const TrailExpand(gpxData: _gpx),
  );

  Future<void> open(
    WidgetTester tester,
    Trail trail, {
    bool online = true,
  }) async {
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'))
      ..httpClientAdapter = server;
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          apiProvider.overrideWith(() => _StubApi(dio)),
          authProvider.overrideWith(_SignedIn.new),
          onlineStatusProvider.overrideWith(() => _Online(online)),
          categoryProvider.overrideWith(_Categories.new),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Consumer(
            builder: (context, ref, _) {
              ref.watch(authProvider);
              return Scaffold(
                body: TextButton(
                  onPressed: () => showTrailExportSheet(context, trail),
                  child: const Text('open'),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  /// Taps [button] and waits for the files, which are written for real.
  Future<void> export(WidgetTester tester, String button) async {
    await tester.tap(find.text(button));
    for (var i = 0; i < 100; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      if (find.byType(LinearProgressIndicator).evaluate().isEmpty) break;
    }
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(temp.listSync(), isEmpty, reason: 'temporary files are removed');
  }

  Future<void> expireToast(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 6));

  testWidgets('saves the route alone as GPX', (tester) async {
    await open(tester, trail);
    await export(tester, 'Save');
    expect(name, 'Lake Loop.gpx');
    expect(text, contains('<name>Lake: Loop</name>'));
    expect(text, contains('<keywords>Hiking, Banff</keywords>'));
    expect(text, isNot(contains('example.com')));
    expect(server.paths, isEmpty);
    expect(find.text('Export trail'), findsNothing);
    await expireToast(tester);
  });

  testWidgets('shares GeoJSON', (tester) async {
    await open(tester, trail);
    await tester.tap(find.text('GeoJSON'));
    await tester.pump();
    await export(tester, 'Share');
    expect(name, 'Lake Loop.geojson');
    expect(jsonDecode(text!)['features'], hasLength(1));
  });

  testWidgets('puts photos and the summit book into a ZIP', (tester) async {
    await open(tester, trail);
    await tester.tap(find.text('Select all'));
    await tester.tap(find.text('Summit Book'));
    await tester.pump();
    await export(tester, 'Save');
    expect(name, 'Lake Loop.zip');
    expect(entries.keys, [
      'Lake Loop.gpx',
      'Lake Loop - Summit Book.csv',
      'Photos & Videos/a.jpg',
      'Photos & Videos/b.jpg',
      'Photos & Videos/c.mp4',
    ]);
    expect(
      entries['Lake Loop - Summit Book.csv'],
      '2026-08-08,"Wind, rain"\r\n',
    );
    expect(
      entries['Photos & Videos/a.jpg'],
      'bytes of /api/v1/files/trails/t/a.jpg',
    );
    await expireToast(tester);
  });

  testWidgets('only the ticked photos are included', (tester) async {
    await open(tester, trail);
    final thumbnails = find.byType(ExportThumbnail);
    expect(thumbnails, findsNWidgets(3));
    expect(find.text('0 of 3 selected'), findsOneWidget);

    await tester.tap(find.text('Select all'));
    await tester.pump();
    expect(find.text('3 of 3 selected'), findsOneWidget);
    await tester.tap(find.text('Deselect all'));
    await tester.pump();
    expect(find.text('0 of 3 selected'), findsOneWidget);

    await tester.tap(thumbnails.at(1));
    await tester.tap(thumbnails.at(2));
    await tester.tap(thumbnails.at(2));
    await tester.pump();
    expect(find.text('1 of 3 selected'), findsOneWidget);
    await export(tester, 'Save');
    expect(entries.keys, ['Lake Loop.gpx', 'Photos & Videos/b.jpg']);
    await expireToast(tester);
  });

  testWidgets('the buttons stay in view with many photos', (tester) async {
    await open(
      tester,
      trail.copyWith(photos: [for (var i = 0; i < 200; i++) '$i.jpg']),
    );
    expect(find.text('Save').hitTestable(), findsOneWidget);
    // Not all 200 at once.
    expect(
      find.byType(ExportThumbnail).evaluate().length,
      inExclusiveRange(0, 100),
    );
  });

  testWidgets('a photo that fails stops the export', (tester) async {
    server.photosFail = true;
    await open(tester, trail);
    await tester.tap(find.text('Select all'));
    await tester.pump();
    await export(tester, 'Save');
    expect(name, isNull);
    expect(find.text('The trail could not be exported.'), findsOneWidget);
  });

  testWidgets('offline only what is on the device is offered', (tester) async {
    await open(tester, trail, online: false);
    expect(find.text('Needs a connection'), findsNWidgets(2));
    await export(tester, 'Save');
    expect(name, 'Lake Loop.gpx');
    await expireToast(tester);
  });

  testWidgets('a recording that is not uploaded has no summit book', (
    tester,
  ) async {
    final photos = Directory.systemTemp.createTempSync('photos');
    addTearDown(() => photos.deleteSync(recursive: true));
    final photo = File(p.join(photos.path, 'mine.jpg'))
      ..writeAsStringSync('mine');
    await open(
      tester,
      trail.copyWith(
        id: '',
        gpx: null,
        photos: const [],
        localPhotos: [photo.path],
        syncState: TrailSyncState.pending,
      ),
      online: false,
    );
    expect(find.text('Summit Book'), findsNothing);
    await tester.tap(find.text('Select all'));
    await tester.pump();
    await export(tester, 'Save');
    expect(entries['Photos & Videos/mine.jpg'], 'mine');
    expect(entries['Lake Loop.gpx'], contains('<author><name>me</name>'));
    expect(photo.existsSync(), isTrue);
    await expireToast(tester);
  });

  testWidgets('stays open when the user backs out', (tester) async {
    debugSaveExport = (_, _) async => false;
    await open(tester, trail);
    await export(tester, 'Save');
    expect(find.text('Export trail'), findsOneWidget);
  });
}
