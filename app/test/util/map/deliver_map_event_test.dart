import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:wanderer/util/map/deliver_map_event.dart';

class _Host extends StatefulWidget {
  const _Host();

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  @override
  Widget build(BuildContext context) => const SizedBox();
}

void main() {
  const click = ml.MapEventClick(
    point: ml.Geographic(lon: 0, lat: 0),
    screenPoint: Offset.zero,
  );

  testWidgets('delivers a click outside the native callback', (tester) async {
    await tester.pumpWidget(const _Host());
    final events = <ml.MapEvent>[];
    deliverMapEvent(tester.state(find.byType(_Host)), click, events.add);

    expect(events, isEmpty);
    // Microtasks alone must not deliver it: they do not run on a device until
    // the isolate wakes up.
    await Future<void>.microtask(() {});
    expect(events, isEmpty);

    await tester.pump(const Duration(milliseconds: 1));
    expect(events, [click]);
  });

  testWidgets('drops a click when the map is gone', (tester) async {
    await tester.pumpWidget(const _Host());
    final events = <ml.MapEvent>[];
    deliverMapEvent(tester.state(find.byType(_Host)), click, events.add);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 1));
    expect(events, isEmpty);
  });

  testWidgets('delivers other events immediately', (tester) async {
    await tester.pumpWidget(const _Host());
    final events = <ml.MapEvent>[];
    deliverMapEvent(
      tester.state(find.byType(_Host)),
      const ml.MapEventCameraIdle(),
      events.add,
    );
    expect(events, hasLength(1));
  });
}
