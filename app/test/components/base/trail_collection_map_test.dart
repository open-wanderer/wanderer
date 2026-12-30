import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:wanderer/components/base/trail_collection_map.dart';
import 'package:wanderer/components/map/map_skeleton.dart';
import 'package:wanderer/provider/map_style_json_provider.dart';

void main() {
  testWidgets('shows a skeleton instead of the map while the page slides in', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [mapStyleJsonProvider.overrideWith((ref) async => '{}')],
        child: MaterialApp(navigatorKey: navigator, home: const SizedBox()),
      ),
    );
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const TrailCollectionMap(showSkeleton: true),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      tester.widget<MapSkeleton>(find.byType(MapSkeleton)).visible,
      isTrue,
    );
    expect(find.byType(ml.MapLibreMap), findsNothing);
  });
}
