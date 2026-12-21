import 'package:flutter/material.dart';
import 'package:flutter_form_builder/flutter_form_builder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/components/base/inline_error_line.dart';
import 'package:wanderer/components/base/wanderer_text_area.dart';
import 'package:wanderer/theme/theme.dart';

final _formKey = GlobalKey<FormBuilderState>();

Widget _harness(
  Widget Function() area, {
  Map<String, dynamic> initialValue = const {},
  Brightness brightness = Brightness.light,
  ValueNotifier<int>? rebuilds,
}) {
  Widget form() => FormBuilder(
    key: _formKey,
    initialValue: initialValue,
    child: SingleChildScrollView(child: area()),
  );
  return MaterialApp(
    theme: AppTheme.createTheme(brightness),
    home: Scaffold(
      body: rebuilds == null
          ? form()
          : ValueListenableBuilder<int>(
              valueListenable: rebuilds,
              builder: (_, _, _) => form(),
            ),
    ),
  );
}

TextField _field(WidgetTester tester) =>
    tester.widget<TextField>(find.byType(TextField));

TextEditingController _controller(WidgetTester tester) =>
    _field(tester).controller!;

Future<void> _type(WidgetTester tester, String text, {int? caret}) async {
  await tester.showKeyboard(find.byType(TextField));
  tester.testTextInput.updateEditingValue(
    TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: caret ?? text.length),
    ),
  );
  await tester.pump();
}

void main() {
  group('existing behaviour', () {
    testWidgets('shows its initial value with the cursor behind it', (
      tester,
    ) async {
      await tester.pumpWidget(
        _harness(
          () => WandererTextArea(
            name: 'd',
            initialValue: 'a note',
            label: 'Description',
          ),
        ),
      );

      expect(find.text('Description'), findsOneWidget);
      expect(_controller(tester).text, 'a note');
      expect(
        _controller(tester).selection,
        const TextSelection.collapsed(offset: 6),
      );
    });

    testWidgets('takes the initial value of the form', (tester) async {
      await tester.pumpWidget(
        _harness(
          () => WandererTextArea(name: 'd'),
          initialValue: {'d': 'from the form'},
        ),
      );

      expect(_controller(tester).text, 'from the form');
    });

    testWidgets('reports what is typed and saves it', (tester) async {
      final seen = <String?>[];
      await tester.pumpWidget(
        _harness(() => WandererTextArea(name: 'd', onChanged: seen.add)),
      );

      await _type(tester, 'hello');

      expect(seen, ['hello']);
      _formKey.currentState!.save();
      expect(_formKey.currentState!.value['d'], 'hello');
    });

    testWidgets('reset returns to the initial value', (tester) async {
      await tester.pumpWidget(
        _harness(() => WandererTextArea(name: 'd', initialValue: 'first')),
      );
      await _type(tester, 'changed');

      _formKey.currentState!.reset();
      await tester.pump();

      expect(_controller(tester).text, 'first');
      expect(_formKey.currentState!.fields['d']!.value, 'first');
    });

    testWidgets('reset without an initial value empties the field', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(() => WandererTextArea(name: 'd')));
      await _type(tester, 'changed');

      _formKey.currentState!.reset();
      await tester.pump();

      expect(_controller(tester).text, '');
    });

    testWidgets('shows a value set from outside', (tester) async {
      await tester.pumpWidget(
        _harness(() => WandererTextArea(name: 'd', initialValue: 'first')),
      );

      _formKey.currentState!.fields['d']!.didChange('second');
      await tester.pump();
      expect(_controller(tester).text, 'second');
      expect(
        _controller(tester).selection,
        const TextSelection.collapsed(offset: 6),
      );

      _formKey.currentState!.patchValue({'d': 'third'});
      await tester.pump();
      expect(_controller(tester).text, 'third');

      _formKey.currentState!.fields['d']!.setValue('fourth');
      await tester.pump();
      expect(_controller(tester).text, 'fourth');
    });

    testWidgets('clears the text when the value is set to null', (
      tester,
    ) async {
      await tester.pumpWidget(
        _harness(() => WandererTextArea(name: 'd', initialValue: 'first')),
      );

      _formKey.currentState!.fields['d']!.didChange(null);
      await tester.pump();

      expect(_controller(tester).text, '');
    });

    testWidgets('disabled does not accept input', (tester) async {
      await tester.pumpWidget(
        _harness(() => WandererTextArea(name: 'd', disabled: true)),
      );

      expect(_field(tester).enabled, isFalse);
    });

    testWidgets('shows a validation error as an error line', (tester) async {
      await tester.pumpWidget(
        _harness(
          () => WandererTextArea(
            name: 'd',
            validator: (v) => (v ?? '').isEmpty ? 'Required' : null,
          ),
        ),
      );

      _formKey.currentState!.validate();
      await tester.pump();

      final line = find.byType(InlineErrorLine);
      expect(line, findsOneWidget);
      expect(
        find.descendant(of: line, matching: find.text('Required')),
        findsOneWidget,
      );
    });

    testWidgets('shows an error set by the program', (tester) async {
      await tester.pumpWidget(_harness(() => WandererTextArea(name: 'd')));

      _formKey.currentState!.fields['d']!.invalidate('Too short');
      await tester.pump();

      expect(find.text('Too short'), findsOneWidget);
    });
  });

  group('cursor', () {
    testWidgets('stays where it is when the parent rebuilds', (tester) async {
      final rebuilds = ValueNotifier(0);
      await tester.pumpWidget(
        _harness(() => WandererTextArea(name: 'd'), rebuilds: rebuilds),
      );
      await _type(tester, 'hello world', caret: 5);

      rebuilds.value++;
      await tester.pump();

      expect(_controller(tester).text, 'hello world');
      expect(
        _controller(tester).selection,
        const TextSelection.collapsed(offset: 5),
      );
    });

    testWidgets(
      'stays behind the insertion when the user types in the middle',
      (tester) async {
        await tester.pumpWidget(_harness(() => WandererTextArea(name: 'd')));
        await _type(tester, 'hello');

        await _type(tester, 'heXllo', caret: 3);
        await _type(tester, 'heXYllo', caret: 4);

        expect(_controller(tester).text, 'heXYllo');
        expect(
          _controller(tester).selection,
          const TextSelection.collapsed(offset: 4),
        );
      },
    );

    testWidgets('keeps the same controller while the widget lives', (
      tester,
    ) async {
      final rebuilds = ValueNotifier(0);
      await tester.pumpWidget(
        _harness(() => WandererTextArea(name: 'd'), rebuilds: rebuilds),
      );
      final first = _controller(tester);

      rebuilds.value++;
      await tester.pump();

      expect(_controller(tester), same(first));
    });
  });

  group('disposal', () {
    testWidgets('disposes the controller and the focus node it made', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(() => WandererTextArea(name: 'd')));
      final controller = _controller(tester);
      final node = _field(tester).focusNode!;

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));

      expect(() => controller.addListener(() {}), throwsFlutterError);
      expect(() => node.addListener(() {}), throwsFlutterError);
    });

    testWidgets('leaves a focus node it was given to its owner', (
      tester,
    ) async {
      final node = FocusNode();
      addTearDown(node.dispose);
      await tester.pumpWidget(
        _harness(() => WandererTextArea(name: 'd', focusNode: node)),
      );

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));

      expect(() => node.addListener(() {}), returnsNormally);
    });
  });

  group('focus', () {
    testWidgets('uses the focus node it was given', (tester) async {
      final node = FocusNode();
      addTearDown(node.dispose);
      await tester.pumpWidget(
        _harness(() => WandererTextArea(name: 'd', focusNode: node)),
      );

      expect(_field(tester).focusNode, same(node));
      node.requestFocus();
      await tester.pump();
      expect(node.hasFocus, isTrue);
    });

    testWidgets('moves to the field when it is invalidated', (tester) async {
      await tester.pumpWidget(_harness(() => WandererTextArea(name: 'd')));

      _formKey.currentState!.fields['d']!.invalidate('Required');
      await tester.pump();

      expect(_field(tester).focusNode!.hasFocus, isTrue);
    });

    testWidgets('passes the text input action on', (tester) async {
      await tester.pumpWidget(
        _harness(
          () => WandererTextArea(
            name: 'd',
            textInputAction: TextInputAction.done,
          ),
        ),
      );

      expect(_field(tester).textInputAction, TextInputAction.done);
    });

    for (final brightness in Brightness.values) {
      testWidgets('draws a 2 dp focus border, ${brightness.name}', (
        tester,
      ) async {
        await tester.pumpWidget(
          _harness(() => WandererTextArea(name: 'd'), brightness: brightness),
        );

        final theme = AppTheme.createTheme(brightness);
        final border =
            _field(tester).decoration!.focusedBorder! as OutlineInputBorder;
        expect(border.borderSide.width, 2);
        expect(
          border.borderSide.color,
          brightness == Brightness.dark
              ? theme.colorScheme.onSurface
              : theme.colorScheme.primary,
        );
      });
    }
  });

  group('hint', () {
    testWidgets('sits between the label and the field', (tester) async {
      await tester.pumpWidget(
        _harness(
          () => WandererTextArea(
            name: 'd',
            label: 'Comment',
            hint: 'Say what is wrong.',
          ),
        ),
      );

      final label = tester.getRect(find.text('Comment'));
      final hint = tester.getRect(find.text('Say what is wrong.'));
      final field = tester.getRect(find.byType(TextField));
      expect(label.bottom, lessThanOrEqualTo(hint.top));
      expect(hint.bottom, lessThanOrEqualTo(field.top));
    });

    testWidgets('is not drawn when it is empty', (tester) async {
      await tester.pumpWidget(
        _harness(() => WandererTextArea(name: 'd', label: 'Comment', hint: '')),
      );

      final label = tester.getRect(find.text('Comment'));
      final field = tester.getRect(find.byType(TextField));
      expect(field.top - label.bottom, 4);
    });
  });

  group('maxLength', () {
    Future<void> pumpLimited(WidgetTester tester, {String? initialValue}) =>
        tester.pumpWidget(
          _harness(
            () => WandererTextArea(
              name: 'd',
              maxLength: 5,
              initialValue: initialValue,
            ),
          ),
        );

    testWidgets('stops typing at the limit', (tester) async {
      await pumpLimited(tester);

      await _type(tester, 'abcde');
      await _type(tester, 'abcdef');

      expect(_controller(tester).text, 'abcde');
      expect(_formKey.currentState!.fields['d']!.value, 'abcde');
    });

    testWidgets('cuts a pasted text at the limit', (tester) async {
      await pumpLimited(tester);

      await _type(tester, 'abcdefghij');

      expect(_controller(tester).text, 'abcde');
      expect(
        _controller(tester).selection,
        const TextSelection.collapsed(offset: 5),
      );
      expect(_formKey.currentState!.fields['d']!.value, 'abcde');
    });

    testWidgets('leaves a character of two units out as a whole', (
      tester,
    ) async {
      await pumpLimited(tester);

      await _type(tester, 'abcd');
      await _type(tester, 'abcd\u{1F600}');

      expect(_controller(tester).text, 'abcd');
    });

    testWidgets('keeps a character of two units that fits', (tester) async {
      await pumpLimited(tester);

      await _type(tester, 'abc\u{1F600}');

      expect(_controller(tester).text, 'abc\u{1F600}');
      expect(_controller(tester).text.length, 5);
    });

    testWidgets('counts units, so two characters of two units end it', (
      tester,
    ) async {
      await pumpLimited(tester);

      await _type(tester, '\u{1F600}\u{1F600}\u{1F600}');

      expect(_controller(tester).text, '\u{1F600}\u{1F600}');
    });

    testWidgets(
      'keeps the text behind the caret when an insertion does not fit',
      (tester) async {
        await pumpLimited(tester);
        await _type(tester, 'abcde');

        await _type(tester, 'abXcde', caret: 3);

        expect(_controller(tester).text, 'abcde');

        await _type(tester, 'abXYZcde', caret: 5);

        expect(_controller(tester).text, 'abcde');
      },
    );

    testWidgets('cuts the tail of an insertion that is only partly too long', (
      tester,
    ) async {
      await pumpLimited(tester);
      await _type(tester, 'abcd');

      await _type(tester, 'aXYZbcd', caret: 4);

      expect(_controller(tester).text, 'aXbcd');
      expect(
        _controller(tester).selection,
        const TextSelection.collapsed(offset: 2),
      );
    });

    testWidgets('does not split a pair when the cut falls inside it', (
      tester,
    ) async {
      await pumpLimited(tester);
      await _type(tester, 'ab');

      await _type(tester, 'a\u{1F600}\u{1F600}b', caret: 5);

      expect(_controller(tester).text, 'a\u{1F600}b');
    });

    testWidgets('shows no counter of its own', (tester) async {
      await pumpLimited(tester);
      await _type(tester, 'abc');

      expect(find.textContaining('/5'), findsNothing);
    });

    testWidgets('does not limit a text without maxLength', (tester) async {
      await tester.pumpWidget(_harness(() => WandererTextArea(name: 'd')));

      await _type(tester, 'a' * 3000);

      expect(_controller(tester).text.length, 3000);
    });

    testWidgets('does not cut a value set from outside', (tester) async {
      await pumpLimited(tester);

      _formKey.currentState!.fields['d']!.didChange('abcdefgh');
      await tester.pump();

      expect(_controller(tester).text, 'abcdefgh');
    });
  });

  group('Utf16LengthLimiter', () {
    TextEditingValue format(String text, int caret, int max) =>
        Utf16LengthLimiter(max).formatEditUpdate(
          const TextEditingValue(),
          TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: caret),
          ),
        );

    test('passes a text within the limit unchanged', () {
      const value = TextEditingValue(
        text: 'abcde',
        selection: TextSelection.collapsed(offset: 2),
      );

      expect(
        const Utf16LengthLimiter(5)
            .formatEditUpdate(const TextEditingValue(), value),
        value,
      );
    });

    test('cuts at the end when the selection is not a caret', () {
      final result = const Utf16LengthLimiter(3).formatEditUpdate(
        const TextEditingValue(),
        const TextEditingValue(text: 'abcdef'),
      );

      expect(result.text, 'abc');
      expect(result.selection, const TextSelection.collapsed(offset: 3));
    });

    test('cuts at the end when the caret sits before the overflow', () {
      expect(format('abcdef', 1, 3).text, 'abc');
    });

    test('drops a pair that straddles the cut at the end', () {
      expect(format('ab\u{1F600}', 4, 3).text, 'ab');
    });

    test('drops the composing range of a cut text', () {
      final result = const Utf16LengthLimiter(3).formatEditUpdate(
        const TextEditingValue(),
        const TextEditingValue(
          text: 'abcdef',
          selection: TextSelection.collapsed(offset: 6),
          composing: TextRange(start: 3, end: 6),
        ),
      );

      expect(result.composing, TextRange.empty);
    });
  });
}
