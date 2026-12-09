// Stub shapes are duplicated from `trail_dropdown_elevation_test.dart` because
// test files do not import each other.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/components/trail/summit_log_elevation_menu.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/summit_log.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/provider/trail/elevation_provider.dart';
import 'package:wanderer/provider/welcome/server_compatibility_provider.dart';

class _StubApi extends Api {
  _StubApi(this._dio);

  final Dio _dio;

  @override
  Dio build() => _dio;
}

class _ElevationAdapter implements HttpClientAdapter {
  _ElevationAdapter({
    this.correctStatus = 200,
    this.correctBody = const {
      'id': 'sumlog123456789',
      'elevation_gain': 100,
      'elevation_loss': 90,
    },
    this.hold,
  });

  final int correctStatus;
  final Map<String, Object?> correctBody;

  /// Holds the correction's answer until it completes.
  final Completer<void>? hold;
  final List<RequestOptions> requests = [];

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
    if (options.path == '/elevation/correct') {
      await hold?.future;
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
  bool terrain = false,
  bool fileHeights = true,
}) => SummitLog(
  id: id,
  date: '2024-05-01',
  collectionId: 'summit_logs',
  collectionName: 'summit_logs',
  author: author,
  gpx: gpx,
  trail: trail,
  elevationDem: terrain,
  fileHasElevation: fileHeights,
  created: DateTime(2024),
  updated: DateTime(2024),
);

Widget _harness(
  SummitLog log,
  _ElevationAdapter adapter, {
  bool terrainAvailable = true,
}) {
  final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
    ..httpClientAdapter = adapter;
  return ProviderScope(
    overrides: [
      apiProvider.overrideWith(() => _StubApi(dio)),
      terrainElevationAvailableProvider.overrideWithValue(terrainAvailable),
    ],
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

Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.byType(PopupMenuButton<ElevationDirection>));
  await tester.pumpAndSettle();
}

PopupMenuButton<ElevationDirection> _button(WidgetTester tester) => tester
    .widget<PopupMenuButton<ElevationDirection>>(
      find.byType(PopupMenuButton<ElevationDirection>),
    );

/// Steps instead of pumpAndSettle, which never settles while a spinner runs.
Future<void> _pumpSteps(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.pump(const Duration(milliseconds: 400));
  }
}

final _ellipsis = find.byWidgetPredicate(
  (w) => w is FaIcon && w.icon == FontAwesomeIcons.ellipsisVertical.data,
);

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
      final adapter = _ElevationAdapter();
      await tester.pumpWidget(_harness(_log(terrain: false), adapter));
      await _openMenu(tester);

      expect(find.text(updateText), findsOneWidget);
      expect(find.text(resetText), findsNothing);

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
      final adapter = _ElevationAdapter();
      await tester.pumpWidget(
        _harness(_log(terrain: true, fileHeights: true), adapter),
      );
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
        _harness(_log(terrain: true, fileHeights: false), _ElevationAdapter()),
      );

      expect(find.byType(PopupMenuButton<ElevationDirection>), findsNothing);
    });

    testWidgets('terrain unavailable leaves no menu button', (tester) async {
      await tester.pumpWidget(
        _harness(_log(), _ElevationAdapter(), terrainAvailable: false),
      );

      expect(find.byType(PopupMenuButton<ElevationDirection>), findsNothing);
    });

    testWidgets(
      'terrain unavailable offers Reset for a corrected log with file heights',
      (tester) async {
        final adapter = _ElevationAdapter();
        await tester.pumpWidget(
          _harness(
            _log(terrain: true, fileHeights: true),
            adapter,
            terrainAvailable: false,
          ),
        );
        await _openMenu(tester);

        expect(find.text(resetText), findsOneWidget);
        expect(find.text(updateText), findsNothing);

        await tester.tap(find.text(resetText));
        await tester.pumpAndSettle();

        expect(adapter.correctRequests.single.data['direction'], 'file');
        await tester.pump(const Duration(seconds: 5));
      },
    );

    testWidgets('a second tap during a correction sends nothing', (
      tester,
    ) async {
      final hold = Completer<void>();
      final adapter = _ElevationAdapter(hold: hold);
      await tester.pumpWidget(_harness(_log(), adapter));
      await _openMenu(tester);

      await tester.tap(find.text(updateText));
      await _pumpSteps(tester);
      expect(adapter.correctRequests, hasLength(1));

      expect(
        find.descendant(
          of: find.byType(PopupMenuButton<ElevationDirection>),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(_ellipsis, findsNothing);
      expect(_button(tester).enabled, isFalse);

      await tester.tap(
        find.byType(PopupMenuButton<ElevationDirection>),
        warnIfMissed: false,
      );
      await _pumpSteps(tester);
      expect(find.text(updateText), findsNothing);
      expect(adapter.correctRequests, hasLength(1));

      hold.complete();
      await _pumpSteps(tester);

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(_ellipsis, findsOneWidget);
      expect(_button(tester).enabled, isTrue);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a log without a gpx leaves no menu button', (tester) async {
      await tester.pumpWidget(_harness(_log(gpx: null), _ElevationAdapter()));

      expect(find.byType(PopupMenuButton<ElevationDirection>), findsNothing);
    });

    testWidgets('a 502 terrain_failed answer shows the generic text', (
      tester,
    ) async {
      final adapter = _ElevationAdapter(
        correctStatus: 502,
        correctBody: const {'message': 'terrain_failed'},
      );
      await tester.pumpWidget(_harness(_log(), adapter));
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
        correctStatus: 422,
        correctBody: const {'message': 'no_terrain_data'},
      );
      await tester.pumpWidget(_harness(_log(), adapter));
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
