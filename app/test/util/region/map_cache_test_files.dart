import 'dart:convert';
import 'dart:typed_data';

List<int> _varint(int value) {
  final bytes = <int>[];
  var rest = value;
  while (rest >= 0x80) {
    bytes.add((rest & 0x7F) | 0x80);
    rest >>= 7;
  }
  bytes.add(rest);
  return bytes;
}

List<int> _lengthDelimited(int field, List<int> payload) => [
  ..._varint(field << 3 | 2),
  ..._varint(payload.length),
  ...payload,
];

/// A glyph range file the way the map renders it: one font stack message with
/// a name, a range and [glyphs] glyph entries.
Uint8List glyphFile(String fontstack, String range, {int glyphs = 8}) {
  final stack = <int>[
    ..._lengthDelimited(1, utf8.encode(fontstack)),
    ..._lengthDelimited(2, utf8.encode(range)),
    for (var i = 0; i < glyphs; i++)
      ..._lengthDelimited(3, List<int>.filled(40 + i, i + 1)),
  ];
  return Uint8List.fromList(_lengthDelimited(1, stack));
}

/// A glyph file for a range without characters: a font stack with only its
/// name and range.
Uint8List emptyGlyphFile() =>
    glyphFile('Noto Sans Regular', '0-255', glyphs: 0);

List<int> _pngChunk(String type, List<int> data) => [
  (data.length >> 24) & 0xFF,
  (data.length >> 16) & 0xFF,
  (data.length >> 8) & 0xFF,
  data.length & 0xFF,
  ...ascii.encode(type),
  ...data,
  0,
  0,
  0,
  0,
];

/// A small PNG: signature, header, one data chunk and the end chunk. The
/// checksums are zero, which the check does not look at.
Uint8List pngFile() => Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  ..._pngChunk('IHDR', [0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0]),
  ..._pngChunk('IDAT', List<int>.filled(30, 7)),
  ..._pngChunk('IEND', const []),
]);

Uint8List spriteJsonFile() =>
    Uint8List.fromList(utf8.encode('{"marker":{"x":0,"y":0,"width":8}}'));

Uint8List htmlPage() => Uint8List.fromList(
  utf8.encode('<!DOCTYPE html><html><body>Not here</body></html>'),
);
