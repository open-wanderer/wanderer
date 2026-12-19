import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/components/trail/track_transform_switches.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/util/route/track_options.dart';

void main() {
  TrackOptions options({
    bool showFollowRoads = true,
    bool showTerrain = true,
    bool terrain = false,
    bool terrainEnabled = true,
    bool terrainOnUpload = false,
  }) => (
    showFollowRoads: showFollowRoads,
    followRoadsEnabled: true,
    showTerrain: showTerrain,
    terrain: terrain,
    terrainEnabled: terrainEnabled,
    terrainOnUpload: terrainOnUpload,
  );

  Future<List<String>> pump(
    WidgetTester tester,
    TrackOptions options, {
    bool followRoads = false,
    bool savedTrack = false,
    bool busy = false,
  }) async {
    final changes = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: TrackTransformSwitches(
            options: options,
            savedTrack: savedTrack,
            busy: busy,
            followRoads: followRoads,
            onFollowRoads: ({required followRoads}) async =>
                changes.add('roads $followRoads'),
            onTerrain: ({required terrain}) async =>
                changes.add('terrain $terrain'),
          ),
        ),
      ),
    );
    await tester.pump();
    return changes;
  }

  final roads = find.text('Follow roads');
  final heights = find.text('Recalculate heights');

  testWidgets('each switch reports its own change', (tester) async {
    final changes = await pump(tester, options());

    await tester.tap(roads);
    await tester.tap(heights);
    expect(changes, ['roads true', 'terrain true']);
  });

  testWidgets('renders nothing when no switch is offered', (tester) async {
    await pump(tester, options(showFollowRoads: false, showTerrain: false));
    expect(find.byType(Switch), findsNothing);
  });

  testWidgets('explains why terrain heights follow the snap', (tester) async {
    final changes = await pump(
      tester,
      options(terrain: true, terrainEnabled: false),
      followRoads: true,
    );
    expect(
      find.textContaining('snapped points have no elevation'),
      findsOneWidget,
    );

    await tester.tap(heights);
    expect(changes, isEmpty);
  });

  testWidgets('says when the server applies the heights', (tester) async {
    await pump(tester, options(terrain: true, terrainOnUpload: true));
    expect(find.textContaining('when the trail is uploaded'), findsOneWidget);
  });

  testWidgets('a saved track describes what the snap replaces', (tester) async {
    await pump(tester, options(showTerrain: false), savedTrack: true);
    expect(find.textContaining('saved track'), findsOneWidget);
  });

  testWidgets('shows progress while a transform runs', (tester) async {
    await pump(tester, options(), busy: true);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
  });
}
