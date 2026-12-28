import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Loads the font of the app. The test font is a square per character, far
/// wider than what a phone shows. It also stands in for the platform's
/// monospace font, whose characters are about as wide.
Future<void> loadAppFont() async {
  for (final family in ['IBMPlexSans', 'monospace']) {
    final loader = FontLoader(family);
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      loader.addFont(
        rootBundle.load('assets/fonts/IBMPlexSans/IBMPlexSans-$weight.ttf'),
      );
    }
    await loader.load();
  }
}

/// The number of lines the text found by [finder] is drawn on.
int lineCount(WidgetTester tester, Finder finder) {
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: finder, matching: find.byType(RichText)),
  );
  final length = paragraph.text.toPlainText().length;
  return paragraph
      .getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: length))
      .map((box) => box.top.round())
      .toSet()
      .length;
}
