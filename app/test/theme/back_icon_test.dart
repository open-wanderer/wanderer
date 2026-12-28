import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/theme/theme.dart';

void main() {
  Future<void> pump(WidgetTester tester, Widget button) => tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.createTheme(Brightness.light),
      home: Scaffold(body: button),
    ),
  );

  testWidgets('a plain back button is named by its icon', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(
      tester,
      IconButton(icon: const BackButtonIcon(), onPressed: () {}),
    );

    expect(
      tester.getSemantics(find.byType(BackButtonIcon)),
      isSemantics(label: 'Back', isButton: true),
    );
    semantics.dispose();
  });

  testWidgets('a BackButton is not named twice', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, BackButton(onPressed: () {}));

    expect(
      tester.getSemantics(find.byType(BackButtonIcon)),
      isSemantics(label: '', tooltip: 'Back', isButton: true),
    );
    semantics.dispose();
  });
}
