// Stub shapes are duplicated from `trail_dropdown_elevation_test.dart` because
// test files do not import each other.

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/components/trail/summit_log_elevation_menu.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/summit_log.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/provider/trail/elevation_provider.dart';

class _StubApi extends Api {
  _StubApi(this._dio);

  final Dio _dio;

  @override
  Dio build() => _dio;
}

class _ElevationAdapter implements HttpClientAdapter {
  _ElevationAdapter({
    this.stateStatus = 200,
    this.terrainAvailable = true,
    this.correctable = true,
    this.terrain = false,
    this.fileHeights = true,
    this.correctStatus = 200,
    this.correctBody = const {
      'id': 'sumlog123456789',
      'elevation_gain': 100,
      'elevation_loss': 90,
      'terrain': true,
      'file_heights': true,
    },
  });

  final int stateStatus;
  final bool terrainAvailable;
  final bool correctable;
  final bool terrain;
  final bool fileHeights;
  final int correctStatus;
  final Map<String, Object?> correctBody;
  final List<RequestOptions> requests = [];

  List<RequestOptions> get stateRequests =>
      requests.where((r) => r.path == '/elevation/state').toList();
  List<RequestOptions> get correctRequests =>
      requests.where((r) => r.path == '/elevation/correct').toList();

  ResponseBody _json(int status, Object body) => ResponseBody.fromString(
    jsonEncode(body),
    status,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (options.path == '/elevation/state') {
      if (stateStatus != 200) return _json(stateStatus, {'message': 'x'});
      final ids = (options.data as Map)['ids'] as List;
      return _json(200, {
        'terrain_available': terrainAvailable,
        'records': {
          for (final id in ids)
            id: {
              'correctable': correctable,
              'terrain': terrain,
              'file_heights': fileHeights,
            },
        },
      });
    }
    if (options.path == '/elevation/correct') {
      return _json(correctStatus, correctBody);
    }
    return _json(404, {'message': 'not found'});
  }

  @override
  void close({bool force = false}) {}
}

SummitLog _log({
  String id = 'sumlog123456789',
  String author = 'actor-id',
  String? gpx = 'track.gpx',
  String? trail = 'trail12345678901',
}) => SummitLog(
  id: id,
  date: '2024-05-01',
  collectionId: 'summit_logs',
  collectionName: 'summit_logs',
  author: author,
  gpx: gpx,
  trail: trail,
  created: DateTime(2024),
  updated: DateTime(2024),
);

Widget _harness(SummitLog log, _ElevationAdapter adapter) {
  final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
    ..httpClientAdapter = adapter;
  return ProviderScope(
    overrides: [apiProvider.overrideWith(() => _StubApi(dio))],
    child: MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      home: Scaffold(
        body: Center(child: SummitLogElevationMenu(summitLog: log)),
      ),
    ),
  );
}

/// Dio hands the stub response over through stream and timer hops, which only
/// advance as the fake clock does.
Future<void> _settleState(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.byType(PopupMenuButton<ElevationDirection>));
  await tester.pumpAndSettle();
}

const updateText = 'Update elevation with terrain data';
const resetText = "Reset elevation data";

void main() {
  group('summitLogHasElevationMenu', () {
    test('is true for the own log with a gpx', () {
      expect(summitLogHasElevationMenu(_log(), 'actor-id'), isTrue);
    });

    test("is false for another author's log", () {
      expect(
        summitLogHasElevationMenu(_log(author: 'someone-else'), 'actor-id'),
        isFalse,
      );
    });

    test('is false for a log without a gpx', () {
      expect(summitLogHasElevationMenu(_log(gpx: null), 'actor-id'), isFalse);
      expect(summitLogHasElevationMenu(_log(gpx: ''), 'actor-id'), isFalse);
    });

    test('is false without an actor id', () {
      expect(summitLogHasElevationMenu(_log(), null), isFalse);
      expect(summitLogHasElevationMenu(_log(author: ''), ''), isFalse);
    });

    test('is false for a log without an id', () {
      expect(summitLogHasElevationMenu(_log(id: ''), 'actor-id'), isFalse);
    });
  });

  group('SummitLogElevationMenu', () {
    testWidgets('offers the terrain numbers and corrects the log', (
      tester,
    ) async {
      final adapter = _ElevationAdapter(terrain: false);
      await tester.pumpWidget(_harness(_log(), adapter));
      await _settleState(tester);
      await _openMenu(tester);

      expect(find.text(updateText), findsOneWidget);
      expect(find.text(resetText), findsNothing);
      expect(adapter.stateRequests.single.data, {
        'collection': 'summit_logs',
        'ids': ['sumlog123456789'],
      });

      await tester.tap(find.text(updateText));
      await tester.pumpAndSettle();

      expect(adapter.correctRequests, hasLength(1));
      expect(adapter.correctRequests.single.data, {
        'collection': 'summit_logs',
        'id': 'sumlog123456789',
        'direction': 'dem',
      });
      final container = ProviderScope.containerOf(
        tester.element(find.byType(SummitLogElevationMenu)),
      );
      final toasts = container.read(toastProvider);
      expect(toasts, hasLength(1));
      expect(toasts.single.type, ToastType.success);
      expect(toasts.single.text, 'Elevation updated');

      // The toast schedules a self-removal timer; flush it before teardown.
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a corrected log with file heights offers the file heights', (
      tester,
    ) async {
      final adapter = _ElevationAdapter(terrain: true, fileHeights: true);
      await tester.pumpWidget(_harness(_log(), adapter));
      await _settleState(tester);
      await _openMenu(tester);

      expect(find.text(resetText), findsOneWidget);
      expect(find.text(updateText), findsNothing);

      await tester.tap(find.text(resetText));
      await tester.pumpAndSettle();

      expect(adapter.correctRequests.single.data['direction'], 'file');
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a corrected log without file heights has no menu button', (
      tester,
    ) async {
      await tester.pumpWidget(
        _harness(_log(), _ElevationAdapter(terrain: true, fileHeights: false)),
      );
      await _settleState(tester);

      expect(find.byType(PopupMenuButton<ElevationDirection>), findsNothing);
    });

    testWidgets('terrain unavailable leaves no menu button', (tester) async {
      await tester.pumpWidget(
        _harness(_log(), _ElevationAdapter(terrainAvailable: false)),
      );
      await _settleState(tester);

      expect(find.byType(PopupMenuButton<ElevationDirection>), findsNothing);
    });

    testWidgets('a non-correctable log leaves no menu button', (tester) async {
      await tester.pumpWidget(
        _harness(_log(), _ElevationAdapter(correctable: false)),
      );
      await _settleState(tester);

      expect(find.byType(PopupMenuButton<ElevationDirection>), findsNothing);
    });

    testWidgets('a 404 from an older server leaves no menu button', (
      tester,
    ) async {
      await tester.pumpWidget(
        _harness(_log(), _ElevationAdapter(stateStatus: 404)),
      );
      await _settleState(tester);

      expect(find.byType(PopupMenuButton<ElevationDirection>), findsNothing);
    });

    testWidgets('a 502 terrain_failed answer shows the generic text', (
      tester,
    ) async {
      final adapter = _ElevationAdapter(
        terrain: false,
        correctStatus: 502,
        correctBody: const {'message': 'terrain_failed'},
      );
      await tester.pumpWidget(_harness(_log(), adapter));
      await _settleState(tester);
      await _openMenu(tester);

      await tester.tap(find.text(updateText));
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(SummitLogElevationMenu)),
      );
      final toasts = container.read(toastProvider);
      expect(toasts, hasLength(1));
      expect(toasts.single.type, ToastType.warning);
      expect(
        toasts.single.text,
        'The elevation could not be updated. Nothing was changed.',
      );
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a 422 no_terrain_data answer shows the no-terrain text', (
      tester,
    ) async {
      final adapter = _ElevationAdapter(
        terrain: false,
        correctStatus: 422,
        correctBody: const {'message': 'no_terrain_data'},
      );
      await tester.pumpWidget(_harness(_log(), adapter));
      await _settleState(tester);
      await _openMenu(tester);

      await tester.tap(find.text(updateText));
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(SummitLogElevationMenu)),
      );
      expect(
        container.read(toastProvider).single.text,
        'There is no usable terrain data for this track. Nothing was changed.',
      );
      await tester.pump(const Duration(seconds: 5));
    });
  });
}
