import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/components/resume_session_dialog.dart';
import 'package:wanderer/i18n/app_localizations.dart';

void main() {
  late bool closed;
  late bool? answer;

  Future<void> open(WidgetTester tester) async {
    closed = false;
    answer = null;
    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: Text('map')),
      ),
    );
    showResumeSessionDialog(
      tester.element(find.text('map')),
      prompt: (l10n) => l10n.resume_recording_prompt,
    ).then((value) {
      closed = true;
      answer = value;
    });
    await tester.pumpAndSettle();
    expect(find.text('Resume recording?'), findsOneWidget);
  }

  testWidgets('a tap outside does not close it', (tester) async {
    await open(tester);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('Resume recording?'), findsOneWidget);
    expect(closed, isFalse);
  });

  testWidgets('the system back button does not close it', (tester) async {
    await open(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Resume recording?'), findsOneWidget);
    expect(closed, isFalse);
  });

  for (final (button, expected) in [('Cancel', false), ('Resume', true)]) {
    testWidgets('$button answers $expected', (tester) async {
      await open(tester);
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();
      expect(closed, isTrue);
      expect(answer, expected);
    });
  }

  testWidgets('being removed with its page is not an answer', (tester) async {
    await open(tester);
    Navigator.of(tester.element(find.text('map'))).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const Text('other')),
      (_) => false,
    );
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    expect(answer, isNull);
  });
}
