import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/components/navigation/arrival_banner.dart';
import 'package:wanderer/i18n/app_localizations.dart';

void main() {
  Future<({int Function() closed, int Function() saved})> pump(
    WidgetTester tester, {
    required bool canSave,
  }) async {
    var closed = 0;
    var saved = 0;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: ArrivalBanner(
            onClose: () => closed++,
            canSave: canSave,
            saving: false,
            onSave: () => saved++,
          ),
        ),
      ),
    );
    return (closed: () => closed, saved: () => saved);
  }

  testWidgets('can be closed without saving', (tester) async {
    final calls = await pump(tester, canSave: true);

    await tester.tap(find.byTooltip('Close'));

    expect(calls.closed(), 1);
    expect(calls.saved(), 0);
  });

  testWidgets('offers saving only when there is a track', (tester) async {
    await pump(tester, canSave: false);
    expect(find.text('Save track'), findsNothing);

    final calls = await pump(tester, canSave: true);
    await tester.tap(find.text('Save track'));
    expect(calls.saved(), 1);
  });
}
