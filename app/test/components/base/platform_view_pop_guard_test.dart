import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/components/base/platform_view_pop_guard.dart';

class _Host extends StatefulWidget {
  const _Host();

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> with PlatformViewPopGuard<_Host> {
  @override
  Widget build(BuildContext context) => Text(
    platformViewEntering || platformViewPopping ? 'placeholder' : 'map',
    textDirection: TextDirection.ltr,
  );
}

void main() {
  final navigator = GlobalKey<NavigatorState>();

  Future<void> push(WidgetTester tester, Route<void> route) async {
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigator, home: const SizedBox()),
    );
    navigator.currentState!.push(route);
    await tester.pump();
  }

  testWidgets('shows the map at once on a page that is already there', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: _Host()));
    expect(find.text('map'), findsOneWidget);
  });

  testWidgets('shows the map at once outside of a route', (tester) async {
    await tester.pumpWidget(const _Host());
    expect(find.text('map'), findsOneWidget);
  });

  testWidgets(
    'waits until the page has slid in, and drops out on the way back',
    (tester) async {
      await push(tester, MaterialPageRoute(builder: (_) => const _Host()));
      expect(find.text('map', skipOffstage: false), findsNothing);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('placeholder'), findsOneWidget);

      await tester.pumpAndSettle();
      expect(find.text('map'), findsOneWidget);

      navigator.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('placeholder'), findsOneWidget);
      await tester.pumpAndSettle();
    },
  );

  testWidgets('shows the map on a page that opens without an animation', (
    tester,
  ) async {
    await push(
      tester,
      PageRouteBuilder(
        pageBuilder: (_, _, _) => const _Host(),
        transitionDuration: Duration.zero,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('map'), findsOneWidget);
  });

  testWidgets('does not wait on iOS', (tester) async {
    await push(tester, MaterialPageRoute(builder: (_) => const _Host()));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('map'), findsOneWidget);
    await tester.pumpAndSettle();
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
