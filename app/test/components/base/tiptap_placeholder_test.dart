import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tiptap_flutter/tiptap_flutter.dart';
// ignore: implementation_imports
import 'package:tiptap_flutter/src/editor/rendering/document_renderer.dart';

const _empty = AnnotatedNode(type: 'paragraph', pos: 0, end: 2);
const _filled = AnnotatedNode(
  type: 'paragraph',
  pos: 0,
  end: 4,
  content: [AnnotatedNode(type: 'text', text: 'Hi', pos: 1, end: 3)],
);

Future<void> _pump(
  WidgetTester tester,
  List<AnnotatedNode> blocks, {
  String? placeholder = 'Write here',
}) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: DocumentRenderer(
        doc: AnnotatedNode(type: 'doc', content: blocks),
        placeholder: placeholder,
      ),
    ),
  ),
);

void main() {
  final placeholder = find.text('Write here', findRichText: true);

  testWidgets('shows on an empty paragraph, where typed text will start', (
    tester,
  ) async {
    await _pump(tester, const [_empty]);
    final position = tester.getTopLeft(placeholder);

    await _pump(tester, const [_filled]);
    expect(placeholder, findsNothing);
    expect(tester.getTopLeft(find.text('Hi', findRichText: true)), position);
  });

  testWidgets('is hidden once there is a second block or a list', (
    tester,
  ) async {
    await _pump(tester, const [_empty, _empty]);
    expect(placeholder, findsNothing);

    await _pump(tester, const [
      AnnotatedNode(
        type: 'bulletList',
        content: [
          AnnotatedNode(type: 'listItem', content: [_empty]),
        ],
      ),
    ]);
    expect(placeholder, findsNothing);
  });

  testWidgets('nothing is shown without a placeholder', (tester) async {
    await _pump(tester, const [_empty], placeholder: null);
    expect(placeholder, findsNothing);
  });
}
