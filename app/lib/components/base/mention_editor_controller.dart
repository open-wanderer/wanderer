import 'package:tiptap_flutter/tiptap_flutter.dart';
import 'package:wanderer/util/mentions.dart';

/// Treats mentions as units. To the engine they are links, which could be
/// edited letter by letter until the handle leads to nobody: the cursor never
/// rests inside a mention, typing next to one does not extend it, and
/// backspace removes it as a whole.
class MentionEditorController extends EditorController {
  /// Called after an edit the keyboard does not know about.
  void Function()? onEditedOutsideKeyboard;

  @override
  Future<void> insertText(String text, {Map<String, int>? range}) {
    if (range == null && typingExtendsMention(editorState)) {
      // Not awaited, so that keystrokes keep their order.
      execCommand('unsetMark', 'link').ignore();
    }
    return super.insertText(text, range: range);
  }

  @override
  Future<void> backspace() => deleteBackward(1);

  @override
  Future<void> deleteBackward(int count) async {
    final range = deletionWithMention(editorState, count);
    if (range == null) {
      if (count == 1) return super.backspace();
      return super.deleteBackward(count);
    }
    await deleteRange(range: {'from': range.from, 'to': range.to});
    await settle();
  }

  @override
  Future<void> setTextSelection(int anchor, {int? head}) {
    final doc = editorState?.doc;
    if (head == null || head == anchor) {
      return super.setTextSelection(outsideMention(doc, anchor));
    }
    final forward = anchor < head;
    return super.setTextSelection(
      outsideMention(doc, anchor, before: forward),
      head: outsideMention(doc, head, before: !forward),
    );
  }

  /// Waits until [editorState] contains the last command's result, then
  /// updates the keyboard.
  Future<void> settle() async {
    // The engine reports a new state before it answers the next command.
    await getState();
    onEditedOutsideKeyboard?.call();
  }
}
