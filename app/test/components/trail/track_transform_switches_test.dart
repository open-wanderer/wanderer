import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/components/trail/track_transform_switches.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/provider/online_status_provider.dart';

class _FakeOnlineStatus extends OnlineStatus {
  _FakeOnlineStatus(this.online);
  final bool online;

  @override
  bool build() => online;
}

void main() {
  Future<List<(bool, bool)>> pump(
    WidgetTester tester, {
    required bool online,
    bool followRoads = false,
    bool recalcHeights = false,
    bool savedTrack = false,
    bool busy = false,
  }) async {
    final changes = <(bool, bool)>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          onlineStatusProvider.overrideWith(() => _FakeOnlineStatus(online)),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: TrackTransformSwitches(
              followRoads: followRoads,
              recalcHeights: recalcHeights,
              savedTrack: savedTrack,
              busy: busy,
              onChanged: ({
                required followRoads,
                required recalcHeights,
              }) async => changes.add((followRoads, recalcHeights)),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return changes;
  }

  final roads = find.text('Follow roads');
  final heights = find.text('Recalculate heights');

  testWidgets('a capture offers both switches online', (tester) async {
    final changes = await pump(tester, online: true, recalcHeights: true);
    expect(roads, findsOneWidget);
    expect(heights, findsOneWidget);

    await tester.tap(roads);
    expect(changes, [(true, true)]);
  });

  testWidgets('offline nothing is offered that needs a request', (
    tester,
  ) async {
    await pump(tester, online: false);
    expect(find.byType(Switch), findsNothing);

    await pump(tester, online: false, savedTrack: true);
    expect(find.byType(Switch), findsNothing);
  });

  testWidgets('offline the only active transform can still be undone', (
    tester,
  ) async {
    final changes = await pump(tester, online: false, followRoads: true);
    expect(heights, findsNothing);

    await tester.tap(roads);
    expect(changes, [(false, false)]);
  });

  testWidgets('a saved track offers only Follow roads, undoable offline', (
    tester,
  ) async {
    await pump(tester, online: true, savedTrack: true);
    expect(roads, findsOneWidget);
    expect(heights, findsNothing);

    // A snapped saved track also carries the recalculated-heights flag.
    final changes = await pump(
      tester,
      online: false,
      savedTrack: true,
      followRoads: true,
      recalcHeights: true,
    );
    await tester.tap(roads);
    expect(changes, [(false, false)]);
  });

  testWidgets('switches are disabled while a transform runs', (tester) async {
    final changes = await pump(tester, online: true, busy: true);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    await tester.tap(roads);
    expect(changes, isEmpty);
  });
}
