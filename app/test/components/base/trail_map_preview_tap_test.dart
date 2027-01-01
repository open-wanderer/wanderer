// ignore_for_file: depend_on_referenced_packages, implementation_imports
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:maplibre_platform_interface/maplibre_platform_interface.dart'
    as mpi;
import 'package:wanderer/components/base/trail_map.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/map_style_json_provider.dart';
import 'package:wanderer/provider/region/tile_proxy_provider.dart';

import '../map/map_test_harness.dart';

class _FakeStyle extends ml.StyleController {
  @override
  List<String> getAttributionsSync() => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeMapState extends mpi.MapLibreMapState {
  final _style = _FakeStyle();
  final _controller = FakeMapController();

  @override
  ml.StyleController? get style => _style;

  @override
  void initState() {
    super.initState();
    camera = cameraFor();
    isInitialized = true;
  }

  @override
  Widget buildPlatformWidget(BuildContext context) => const SizedBox.expand();

  @override
  ml.MapCamera getCamera() => camera!;

  @override
  double getMetersPerPixelAtLatitude(double latitude) => 10;

  @override
  Offset toScreenLocation(ml.Geographic g) => _controller.toScreenLocation(g);

  @override
  ml.Geographic toLngLat(Offset o) => _controller.toLngLat(o);

  @override
  List<Offset> toScreenLocations(List<ml.Geographic> l) =>
      _controller.toScreenLocations(l);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePlatform extends mpi.MapLibrePlatform {
  @override
  mpi.MapLibreMapState createWidgetState() => _FakeMapState();
}

void main() {
  testWidgets('a preview map reacts to a tap at once, but not to its info '
      'button', (tester) async {
    mpi.MapLibrePlatform.instance = _FakePlatform();
    var taps = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          mapStyleJsonProvider.overrideWith((ref) async => '{}'),
          tileProxyBaseUrlProvider.overrideWithValue('http://127.0.0.1:1'),
        ],
        child: MaterialApp(
          home: Material(
            child: TrailMap(
              trail: Trail.mock(),
              disabled: true,
              embedded: true,
              onPreviewTap: () => taps++,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    // No time passes between the tap and the check.
    await tester.tapAt(tester.getCenter(find.byType(TrailMap)));
    expect(taps, 1);

    await tester.tap(find.byIcon(Icons.info));
    await tester.pump();
    expect(taps, 1);
  });
}
