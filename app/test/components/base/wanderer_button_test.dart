import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/components/base/wanderer_button.dart';
import 'package:wanderer/theme/theme.dart';

const _longLabel =
    'Diesen Benutzer entsperren und seine Inhalte wieder anzeigen lassen';

Future<void> _pump(
  WidgetTester tester,
  WandererButton button, {
  double width = 800,
  double textScale = 1,
  Brightness brightness = Brightness.light,
}) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.createTheme(brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(body: Center(child: button)),
    ),
  );
}

WandererButton _button({
  String label = 'Save',
  bool primary = false,
  bool secondary = false,
  bool large = false,
  bool loading = false,
  bool disabled = false,
  FaIconData? icon,
  VoidCallback? onPressed,
}) => WandererButton(
  primary: primary,
  secondary: secondary,
  large: large,
  loading: loading,
  disabled: disabled,
  icon: icon,
  onPressed: onPressed ?? () {},
  child: Text(label),
);

void main() {
  group('while loading', () {
    testWidgets('stays in the semantics tree as a disabled button', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pump(
        tester,
        _button(
          label: 'Unblock user',
          primary: true,
          large: true,
          loading: true,
        ),
      );

      final node = tester.getSemantics(find.text('Unblock user'));
      expect(node.label, 'Unblock user');
      expect(node.flagsCollection.isButton, isTrue);
      expect(node.flagsCollection.isEnabled, Tristate.isFalse);
      handle.dispose();
    });
  });

  group('size of a short label', () {
    final cases = <String, (WandererButton, double)>{
      'primary': (_button(primary: true), 52),
      'primary large': (_button(primary: true, large: true), 56),
      'secondary': (_button(secondary: true), 52),
      'secondary large': (_button(secondary: true, large: true), 56),
      'plain': (_button(), 48),
      'plain large': (_button(large: true), 48),
    };

    cases.forEach((name, expected) {
      testWidgets('$name keeps its height', (tester) async {
        await _pump(tester, expected.$1);

        expect(tester.getSize(find.byType(WandererButton)).height, expected.$2);
      });
    });

    testWidgets('a short label does not grow at 320 dp', (tester) async {
      await _pump(tester, _button(primary: true), width: 320);

      expect(tester.getSize(find.byType(WandererButton)).height, 52);
      expect(tester.takeException(), isNull);
    });
  });

  group('a long label at 320 dp and 200 percent text', () {
    final kinds = <String, WandererButton Function()>{
      'primary': () => _button(label: _longLabel, primary: true, large: true),
      'secondary': () =>
          _button(label: _longLabel, secondary: true, large: true),
      'plain': () => _button(label: _longLabel),
      'primary with an icon': () => _button(
        label: _longLabel,
        primary: true,
        icon: FontAwesomeIcons.userCheck,
      ),
    };

    kinds.forEach((name, build) {
      testWidgets('wraps and grows on the $name button', (tester) async {
        await _pump(tester, build(), width: 320, textScale: 2);

        expect(tester.takeException(), isNull);
        final box = tester.getRect(find.byType(WandererButton));
        expect(box.width, lessThanOrEqualTo(320));
        expect(box.height, greaterThan(100));
        final text = tester.getRect(find.text(_longLabel));
        expect(text.left, greaterThanOrEqualTo(0));
        expect(text.right, lessThanOrEqualTo(320));
        expect(text.height, greaterThan(2 * 14 * 2));
      });
    });

    testWidgets('centres the lines', (tester) async {
      await _pump(
        tester,
        _button(label: _longLabel, primary: true),
        width: 320,
        textScale: 2,
      );

      expect(
        DefaultTextStyle.of(tester.element(find.text(_longLabel))).textAlign,
        TextAlign.center,
      );
    });
  });

  group('behaviour', () {
    testWidgets('calls onPressed', (tester) async {
      var taps = 0;
      await _pump(tester, _button(primary: true, onPressed: () => taps++));

      await tester.tap(find.byType(ElevatedButton));

      expect(taps, 1);
    });

    testWidgets('loading hides the label, shows a spinner and ignores taps', (
      tester,
    ) async {
      var taps = 0;
      await _pump(
        tester,
        _button(primary: true, loading: true, onPressed: () => taps++),
      );

      expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 0);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
        tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed,
        isNull,
      );
      await tester.tap(find.byType(ElevatedButton), warnIfMissed: false);
      expect(taps, 0);
    });

    testWidgets('disabled ignores taps and shows no spinner', (tester) async {
      var taps = 0;
      await _pump(
        tester,
        _button(secondary: true, disabled: true, onPressed: () => taps++),
      );

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 1);
      await tester.tap(find.byType(OutlinedButton), warnIfMissed: false);
      expect(taps, 0);
    });

    testWidgets('without a callback it is disabled', (tester) async {
      await _pump(
        tester,
        const WandererButton(primary: true, child: Text('Save')),
      );

      expect(
        tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed,
        isNull,
      );
    });

    testWidgets('shows the icon before the label', (tester) async {
      await _pump(
        tester,
        _button(primary: true, icon: FontAwesomeIcons.userCheck),
      );

      expect(
        tester.getCenter(find.byType(FaIcon)).dx,
        lessThan(tester.getCenter(find.text('Save')).dx),
      );
    });

    testWidgets('shows a tooltip when asked for one', (tester) async {
      await _pump(
        tester,
        WandererButton(
          tooltip: 'Unblock',
          onPressed: () {},
          child: const Text('Save'),
        ),
      );

      expect(find.byTooltip('Unblock'), findsOneWidget);
    });
  });
}
