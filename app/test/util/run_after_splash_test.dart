import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/util/run_after_splash.dart';

// Main opens the "Resume navigation?" and "Resume recording?" dialogs through
// runAfterSplash on a cold start. These tests run it against a real GoRouter
// that leaves the splash through a redirect, as the app's router does.

class _App {
  _App(this.tester, {this.destination = '/map'}) {
    addTearDown(() {
      router.dispose();
      released.dispose();
    });
  }

  final WidgetTester tester;
  final String destination;
  final navigatorKey = GlobalKey<NavigatorState>();
  final released = ValueNotifier(false);

  late final router = GoRouter(
    navigatorKey: navigatorKey,
    refreshListenable: released,
    redirect: (context, state) =>
        state.matchedLocation == '/' && released.value ? destination : null,
    routes: [
      for (final path in ['/', '/map', '/welcome'])
        GoRoute(
          path: path,
          builder: (_, _) => Scaffold(body: Text(path)),
        ),
    ],
  );

  int runs = 0;
  bool dialogClosed = false;

  Future<void> showSplash() async {
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    expect(find.text('/'), findsOneWidget);
  }

  void openDialog() {
    runs++;
    showDialog<bool>(
      context: navigatorKey.currentContext!,
      builder: (_) => const AlertDialog(content: Text('Resume?')),
    ).then((_) => dialogClosed = true);
  }
}

void main() {
  testWidgets('a dialog opened after the splash stays open', (tester) async {
    final app = _App(tester);
    await app.showSplash();

    app.released.value = true;
    runAfterSplash(app.router, app.openDialog);
    await tester.pumpAndSettle();

    expect(find.text('/map'), findsOneWidget);
    expect(find.text('Resume?'), findsOneWidget);
    expect(app.dialogClosed, isFalse);
    expect(app.runs, 1);
  });

  testWidgets('waits for as long as the splash is held', (tester) async {
    final app = _App(tester);
    await app.showSplash();

    runAfterSplash(app.router, app.openDialog);
    await tester.pump(const Duration(seconds: 2));
    expect(app.runs, 0);

    app.released.value = true;
    await tester.pumpAndSettle();
    expect(find.text('Resume?'), findsOneWidget);
    expect(app.dialogClosed, isFalse);
  });

  testWidgets('runs when the splash is already gone', (tester) async {
    final app = _App(tester);
    await app.showSplash();
    app.released.value = true;
    await tester.pumpAndSettle();

    runAfterSplash(app.router, app.openDialog);
    await tester.pumpAndSettle();

    expect(find.text('Resume?'), findsOneWidget);
  });

  testWidgets('does not run on an auth route', (tester) async {
    final app = _App(tester, destination: '/welcome');
    await app.showSplash();

    runAfterSplash(app.router, app.openDialog);
    app.released.value = true;
    await tester.pumpAndSettle();

    expect(find.text('/welcome'), findsOneWidget);
    expect(app.runs, 0);
  });

  testWidgets('does not run once cancelled', (tester) async {
    final app = _App(tester);
    await app.showSplash();

    final cancel = runAfterSplash(app.router, app.openDialog);
    app.released.value = true;
    cancel();
    await tester.pumpAndSettle();

    expect(app.runs, 0);
  });
}
