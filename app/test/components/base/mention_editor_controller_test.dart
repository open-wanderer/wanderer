import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tiptap_flutter/src/engine/tiptap_bridge.dart';
import 'package:tiptap_flutter/tiptap_flutter.dart' hide EngineState;
import 'package:wanderer/components/base/mention_editor_controller.dart';

import '../../support/editor_state.dart';

/// Records the commands instead of sending them to the engine.
class _Bridge extends Fake implements TiptapBridge {
  final engineStates = StreamController<EngineState>.broadcast();
  final states = StreamController<EditorStatePayload>.broadcast();
  final commands = <String>[];

  @override
  Stream<EngineState> get engineStateStream => engineStates.stream;
  @override
  Stream<SchemaMetadata> get schemaReadyStream => const Stream.empty();
  @override
  Stream<EditorStatePayload> get stateChangedStream => states.stream;

  @override
  Future<void> initialize() async => engineStates.add(EngineState.ready);

  Map<String, dynamic> _record(String command) {
    commands.add(command);
    return const {'payload': <String, dynamic>{}};
  }

  @override
  Future<Map<String, dynamic>> insertText(
    String text, {
    Map<String, int>? range,
  }) async => _record('insert "$text"');
  @override
  Future<Map<String, dynamic>> backspace() async => _record('backspace');
  @override
  Future<Map<String, dynamic>> deleteRange({Map<String, int>? range}) async =>
      _record('delete ${range!['from']}-${range['to']}');
  @override
  Future<Map<String, dynamic>> execCommand(String name, [Object? args]) async =>
      _record('$name $args');
  @override
  Future<Map<String, dynamic>> setTextSelection(
    int anchor, {
    int? head,
  }) async => _record('select $anchor ${head ?? ''}'.trim());
}

class _Controller extends MentionEditorController {
  _Controller(this.fake);
  final _Bridge fake;

  @override
  TiptapBridge get bridge => fake;

  // The fake has no state to answer with.
  @override
  Future<EditorStatePayload> getState() async => editorState!;
}

void main() {
  late _Bridge bridge;
  late _Controller controller;
  late int keyboardUpdates;

  setUp(() async {
    bridge = _Bridge();
    keyboardUpdates = 0;
    controller = _Controller(bridge)
      ..onEditedOutsideKeyboard = () => keyboardUpdates++;
    await controller.initialize();
  });

  Future<void> show(List<Object> content, {int? cursor}) async {
    bridge.states.add(stateOf(content, cursor: cursor));
    await pumpEventQueue();
  }

  test('text typed after a mention does not become part of it', () async {
    await show([mention('@anna')]);
    await controller.insertText('x');
    expect(bridge.commands, ['unsetMark link', 'insert "x"']);
  });

  test('other text is typed as usual', () async {
    await show([mention('@anna'), ' ']);
    await controller.insertText('x');
    expect(bridge.commands, ['insert "x"']);
  });

  test('backspace removes a whole mention and tells the keyboard', () async {
    await show(['Hi ', mention('@anna')]);
    await controller.backspace();
    expect(bridge.commands, ['delete 4-9']);
    expect(keyboardUpdates, 1);
  });

  test('deleting several letters next to no mention goes one by one', () async {
    await show(['Hello']);
    await controller.deleteBackward(2);
    expect(bridge.commands, ['backspace', 'backspace']);
    expect(keyboardUpdates, 0);
  });

  test('a tap or selection never ends inside a mention', () async {
    await show(['Hi ', mention('@anna'), ' there']);
    await controller.setTextSelection(6);
    await controller.setTextSelection(6, head: 12);
    await controller.setTextSelection(12, head: 6);
    await controller.setTextSelection(2, head: 6);
    expect(bridge.commands, [
      'select 9',
      'select 4 12',
      'select 12 4',
      'select 2 9',
    ]);
  });
}
