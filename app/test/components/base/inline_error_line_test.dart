import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/components/base/inline_error_line.dart';
import 'package:wanderer/theme/colors.dart';
import 'package:wanderer/theme/theme.dart';

double _contrast(Color a, Color b) {
  final lighter = a.computeLuminance() > b.computeLuminance() ? a : b;
  final darker = identical(lighter, a) ? b : a;
  return (lighter.computeLuminance() + 0.05) /
      (darker.computeLuminance() + 0.05);
}

Widget _harness(Widget child, {Brightness brightness = Brightness.light}) =>
    MaterialApp(
      theme: AppTheme.createTheme(brightness),
      home: Scaffold(body: child),
    );

void main() {
  group('error text colours', () {
    for (final brightness in Brightness.values) {
      final theme = AppTheme.createTheme(brightness);

      test(
        'read at 4.5:1 on the page and the input fill, ${brightness.name}',
        () {
          final color = AppColors.errorText(brightness);

          expect(
            _contrast(color, theme.scaffoldBackgroundColor),
            greaterThanOrEqualTo(4.5),
          );
          expect(
            _contrast(color, theme.inputDecorationTheme.fillColor!),
            greaterThanOrEqualTo(4.5),
          );
        },
      );
    }

    test('are the two tones the design names', () {
      expect(AppColors.errorTextLight, const Color(0xFFDC2626));
      expect(AppColors.errorTextDark, const Color(0xFFF87171));
      expect(AppColors.errorText(Brightness.light), AppColors.errorTextLight);
      expect(AppColors.errorText(Brightness.dark), AppColors.errorTextDark);
    });
  });

  group('InlineErrorLine', () {
    for (final brightness in Brightness.values) {
      testWidgets(
        'draws 14 sp text and its icon in the error colour, ${brightness.name}',
        (tester) async {
          await tester.pumpWidget(
            _harness(const InlineErrorLine('Not sent'), brightness: brightness),
          );

          final text = tester.widget<Text>(find.text('Not sent'));
          expect(text.style!.fontSize, 14);
          expect(text.style!.fontWeight, FontWeight.w400);
          expect(text.style!.color, AppColors.errorText(brightness));
          final icon = tester.widget<FaIcon>(find.byType(FaIcon));
          expect(
            icon.icon!.codePoint,
            FontAwesomeIcons.circleExclamation.codePoint,
          );
          expect(icon.size, 14);
          expect(icon.color, AppColors.errorText(brightness));
        },
      );
    }

    testWidgets('keeps the icon out of the semantics', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(_harness(const InlineErrorLine('Not sent')));

      expect(
        find.ancestor(
          of: find.byType(FaIcon),
          matching: find.byType(ExcludeSemantics),
        ),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Not sent'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('is no live region by default', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(_harness(const InlineErrorLine('Not sent')));

      expect(
        tester.getSemantics(find.text('Not sent')).flagsCollection.isLiveRegion,
        isFalse,
      );
      semantics.dispose();
    });

    testWidgets('is a live region on request', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        _harness(const InlineErrorLine('Not sent', liveRegion: true)),
      );

      expect(
        tester.getSemantics(find.text('Not sent')).flagsCollection.isLiveRegion,
        isTrue,
      );
      semantics.dispose();
    });

    testWidgets('wraps a long text at 320 dp and 200 percent text', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.createTheme(Brightness.light),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: const Scaffold(
            body: InlineErrorLine(
              'This image format is not supported. Use JPEG, PNG or WebP.',
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byType(InlineErrorLine)).height,
        greaterThan(2 * 14 * 1.43 * 2),
      );
      expect(tester.getRect(find.byType(Text)).right, lessThanOrEqualTo(320));
    });
  });
}
