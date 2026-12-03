import 'package:flutter/material.dart';
import 'package:flutter_form_builder/flutter_form_builder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/components/trail/trail_difficulty_picker.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/util/trail/form_data.dart';

void main() {
  testWidgets('keeps, clears and re-rates a trail through the form', (
    tester,
  ) async {
    var trail = Trail.fromJson({
      'id': 'trail-1',
      'name': 'Ridge walk',
      'created': '2026-01-01T00:00:00Z',
      'updated': '2026-01-01T00:00:00Z',
      'difficulty': 'moderate',
    });
    final formKey = GlobalKey<FormBuilderState>();
    final picker = find.byType(DropdownButtonFormField<TrailDifficulty?>);

    Future<void> pumpEditor() => tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: FormBuilder(
            key: formKey,
            child: TrailDifficultyPicker(difficulty: trail.difficulty),
          ),
        ),
      ),
    );

    Future<void> choose(String label) async {
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    Future<String> saveDifficulty() async {
      final form = formKey.currentState!;
      expect(form.saveAndValidate(), isTrue);
      trail = trail.copyWith(
        difficulty:
            form.value[TrailDifficultyPicker.fieldName] as TrailDifficulty?,
      );
      final multipart = await trail.toFormData(isCreate: false);
      return multipart.fields.singleWhere((f) => f.key == 'difficulty').value;
    }

    await pumpEditor();
    expect(find.text('Moderate'), findsOneWidget);
    expect(await saveDifficulty(), 'moderate');

    await choose('Not specified');
    expect(find.text('Not specified'), findsOneWidget);

    final navigator = Navigator.of(tester.element(picker));
    navigator.push(
      MaterialPageRoute<void>(
        builder: (context) => const Scaffold(body: Text('Route planner')),
      ),
    );
    await tester.pumpAndSettle();
    navigator.pop();
    await tester.pumpAndSettle();

    expect(find.text('Not specified'), findsOneWidget);
    expect(await saveDifficulty(), '');
    expect(trail.difficulty, isNull);

    // The editor resets its form onto the saved trail after a successful save.
    await pumpEditor();
    formKey.currentState!.reset();
    await tester.pumpAndSettle();
    expect(find.text('Not specified'), findsOneWidget);
    expect(formKey.currentState!.isDirty, isFalse);

    await choose('Difficult');
    expect(find.text('Difficult'), findsOneWidget);
    expect(await saveDifficulty(), 'difficult');
  });
}
