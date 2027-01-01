import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:skeletonizer/skeletonizer.dart';
import 'package:wanderer/components/base/trail_map.dart';
import 'package:wanderer/components/map/map_skeleton.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/map_style_json_provider.dart';
import 'package:wanderer/provider/region/tile_proxy_provider.dart';

void main() {
  testWidgets('fades out, then stops shimmering', (tester) async {
    Widget skeleton(bool visible) =>
        MaterialApp(home: MapSkeleton(visible: visible));

    await tester.pumpWidget(skeleton(true));
    expect(find.bySubtype<Bone>(), findsOneWidget);

    await tester.pumpWidget(skeleton(false));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.bySubtype<Bone>(), findsOneWidget);

    // Settles only if the endless shimmer is gone.
    await tester.pumpAndSettle();
    expect(find.bySubtype<Bone>(), findsNothing);
  });

  testWidgets('stands in for the trail map while its page slides in', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          mapStyleJsonProvider.overrideWith((_) async => '{"sources": {}}'),
          tileProxyBaseUrlProvider.overrideWithValue('http://127.0.0.1:1/x'),
          themeModeProvider.overrideWithValue(ThemeMode.light),
        ],
        child: MaterialApp(navigatorKey: navigator, home: const SizedBox()),
      ),
    );
    navigator.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => TrailMap(trail: Trail.mock())),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.bySubtype<Bone>(), findsOneWidget);
    expect(find.byType(ml.MapLibreMap), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
