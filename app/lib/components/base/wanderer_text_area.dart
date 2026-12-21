import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_form_builder/flutter_form_builder.dart';
import 'package:wanderer/components/base/inline_error_line.dart';

/// A multi-line plain-text input, mirroring [WandererTextField]'s chrome and
/// `flutter_form_builder` integration for fields that don't need rich text
/// (e.g. `Waypoint.description`, which is stored as plain text).
class WandererTextArea extends FormBuilderField<String> {
  final String? label;
  final String? placeholder;

  /// A line of help between the label and the field.
  final String? hint;
  final bool disabled;
  final int minLines;
  final int? maxLines;

  /// Limit in UTF-16 code units, the unit the server counts in. No counter is
  /// drawn; the form shows its own.
  final int? maxLength;
  final TextInputAction? textInputAction;

  WandererTextArea({
    super.key,
    required super.name,
    super.validator,
    super.initialValue,
    super.onChanged,
    super.focusNode,
    this.label,
    this.placeholder,
    this.hint,
    this.disabled = false,
    this.minLines = 3,
    this.maxLines,
    this.maxLength,
    this.textInputAction,
  }) : super(
         builder: (FormFieldState<String?> field) {
           final state = field as _WandererTextAreaState;
           final theme = Theme.of(field.context);
           final isError = field.hasError;
           final isDark = theme.brightness == Brightness.dark;

           return Column(
             crossAxisAlignment: CrossAxisAlignment.start,
             children: [
               if (label != null && label.isNotEmpty)
                 Padding(
                   padding: const EdgeInsets.only(bottom: 4),
                   child: Text(
                     label,
                     style: theme.textTheme.bodySmall?.copyWith(
                       fontWeight: FontWeight.w600,
                       color: theme.colorScheme.onSurface,
                     ),
                   ),
                 ),
               if (hint != null && hint.isNotEmpty)
                 Padding(
                   padding: const EdgeInsets.only(bottom: 8),
                   child: Text(
                     hint,
                     style: theme.textTheme.bodyMedium?.copyWith(
                       color: theme.colorScheme.onSurface.withValues(
                         alpha: 0.6,
                       ),
                     ),
                   ),
                 ),
               TextField(
                 controller: state._controller,
                 focusNode: state.effectiveFocusNode,
                 onChanged: (val) => field.didChange(val),
                 enabled: !disabled,
                 minLines: minLines,
                 maxLines: maxLines,
                 keyboardType: TextInputType.multiline,
                 textInputAction: textInputAction,
                 inputFormatters: maxLength == null
                     ? null
                     : [Utf16LengthLimiter(maxLength)],
                 textAlignVertical: TextAlignVertical.top,
                 style: TextStyle(
                   color: disabled ? Colors.grey : theme.colorScheme.onSurface,
                 ),
                 decoration: InputDecoration(
                   hintText: placeholder,
                   filled: true,
                   fillColor: isError
                       ? const Color(0xFFFEF2F2)
                       : theme.inputDecorationTheme.fillColor,
                   contentPadding: const EdgeInsets.all(12),
                   enabledBorder: OutlineInputBorder(
                     borderRadius: BorderRadius.circular(6),
                     borderSide: BorderSide(
                       color: isError
                           ? Colors.red.shade400
                           : theme.colorScheme.outline,
                     ),
                   ),
                   focusedBorder: OutlineInputBorder(
                     borderRadius: BorderRadius.circular(6),
                     borderSide: BorderSide(
                       color: isError
                           ? Colors.red.shade400
                           : isDark
                           ? theme.colorScheme.onSurface
                           : theme.colorScheme.primary,
                       width: 2,
                     ),
                   ),
                 ),
               ),
               if (isError)
                 Padding(
                   padding: const EdgeInsets.only(top: 4),
                   child: InlineErrorLine(field.errorText!),
                 ),
             ],
           );
         },
       );

  @override
  FormBuilderFieldState<WandererTextArea, String> createState() =>
      _WandererTextAreaState();
}

/// Owns the controller, so the cursor survives a rebuild of the parent, and
/// keeps it in step with values that arrive from outside the text field.
class _WandererTextAreaState
    extends FormBuilderFieldState<WandererTextArea, String> {
  final _controller = TextEditingController();

  @override
  void initState() {
    super.initState();
    _showInController(value);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  void setValue(String? value, {bool populateForm = true}) {
    super.setValue(value, populateForm: populateForm);
    _showInController(value);
  }

  @override
  void didChange(String? value) {
    _showInController(value);
    super.didChange(value);
  }

  void _showInController(String? value) {
    final text = value ?? '';
    if (_controller.text == text) return;
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

/// Limits a text to [maxLength] UTF-16 code units, which is what
/// `String.length` and the server count. Unlike the framework's limit, which
/// counts characters, it never differs from the server by an emoji.
///
/// An insertion that does not fit loses its own tail, not the text behind the
/// caret, and a character of two units is kept or left out as a whole.
class Utf16LengthLimiter extends TextInputFormatter {
  const Utf16LengthLimiter(this.maxLength);

  final int maxLength;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = newValue.text;
    final overflow = text.length - maxLength;
    if (overflow <= 0) return newValue;

    final selection = newValue.selection;
    var caret = selection.isValid && selection.isCollapsed
        ? selection.end
        : text.length;
    // The caret sits behind what was inserted; without one that fits, cut the
    // end.
    if (caret < overflow) caret = text.length;

    var cutFrom = caret - overflow;
    if (cutFrom > 0 &&
        _isLowSurrogate(text.codeUnitAt(cutFrom)) &&
        _isHighSurrogate(text.codeUnitAt(cutFrom - 1))) {
      cutFrom--;
    }
    return TextEditingValue(
      text: text.substring(0, cutFrom) + text.substring(caret),
      selection: TextSelection.collapsed(offset: cutFrom),
    );
  }

  static bool _isHighSurrogate(int unit) => unit >= 0xD800 && unit <= 0xDBFF;
  static bool _isLowSurrogate(int unit) => unit >= 0xDC00 && unit <= 0xDFFF;
}
