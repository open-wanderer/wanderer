import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:wanderer/util/region/map_cache_path.dart';

/// Suffix of the temporary file a font or icon is written to before it gets
/// its final name.
const String mapCacheTempSuffix = '.download';

/// Whether [bytes] are a whole glyph range file: a protobuf message whose
/// top-level fields end exactly at the end of the file. A file without
/// characters is a few dozen bytes long and valid; an empty file is not.
bool isCompleteGlyphFile(Uint8List bytes) {
  var offset = 0;
  while (offset < bytes.length) {
    final tag = _readVarint(bytes, offset);
    if (tag == null || tag.value >> 3 == 0) return false;
    offset = tag.end;
    switch (tag.value & 7) {
      case 0:
        final value = _readVarint(bytes, offset);
        if (value == null) return false;
        offset = value.end;
      case 1:
        offset += 8;
      case 2:
        final length = _readVarint(bytes, offset);
        if (length == null ||
            length.value < 0 ||
            length.value > bytes.length - length.end) {
          return false;
        }
        offset = length.end + length.value;
      case 5:
        offset += 4;
      default:
        return false;
    }
    if (offset > bytes.length) return false;
  }
  return bytes.isNotEmpty;
}

/// Whether [bytes] are a whole sprite file called [fileName]: a JSON object
/// for `.json`, a PNG that ends with its end chunk for `.png`.
bool isCompleteSpriteFile(String fileName, Uint8List bytes) {
  if (fileName.endsWith('.json')) {
    try {
      return jsonDecode(utf8.decode(bytes)) is Map;
    } catch (_) {
      return false;
    }
  }
  if (fileName.endsWith('.png')) return _isCompletePng(bytes);
  return false;
}

const _pngSignature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
const _pngEndType = [0x49, 0x45, 0x4E, 0x44];

bool _isCompletePng(Uint8List bytes) {
  if (!_hasBytes(bytes, 0, _pngSignature)) return false;
  final data = ByteData.sublistView(bytes);
  var offset = _pngSignature.length;
  // Each chunk is length, type, data, checksum.
  while (offset + 12 <= bytes.length) {
    final end = offset + 12 + data.getUint32(offset);
    if (end > bytes.length) return false;
    if (_hasBytes(bytes, offset + 4, _pngEndType)) return end == bytes.length;
    offset = end;
  }
  return false;
}

bool _hasBytes(Uint8List bytes, int offset, List<int> expected) {
  if (offset + expected.length > bytes.length) return false;
  for (var i = 0; i < expected.length; i++) {
    if (bytes[offset + i] != expected[i]) return false;
  }
  return true;
}

({int value, int end})? _readVarint(Uint8List bytes, int offset) {
  var value = 0;
  for (var i = 0; i < 10; i++) {
    final index = offset + i;
    if (index >= bytes.length) return null;
    final byte = bytes[index];
    value |= (byte & 0x7F) << (7 * i);
    if (byte & 0x80 == 0) return (value: value, end: index + 1);
  }
  return null;
}

/// Deletes the glyph and sprite files under the map cache [root] that are not
/// whole, and the temporary files left by an interrupted download. Returns the
/// number of files deleted. Never throws; meant for `compute()`.
int removeIncompleteMapCacheFiles(String root) {
  var removed = 0;

  void sweep(String directory, bool Function(String name, Uint8List bytes) ok) {
    try {
      for (final entity in Directory(directory).listSync()) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        try {
          final remove =
              name.endsWith(mapCacheTempSuffix) ||
              !ok(name, entity.readAsBytesSync());
          if (remove) {
            entity.deleteSync();
            removed++;
          }
        } catch (_) {}
      }
    } catch (_) {}
  }

  for (final fontstack in allowedFontstacks) {
    sweep(
      p.join(root, 'glyphs', fontstack),
      (name, bytes) => !name.endsWith('.pbf') || isCompleteGlyphFile(bytes),
    );
  }
  sweep(
    p.join(root, 'sprite'),
    (name, bytes) =>
        !isAllowedSpriteFileName(name) || isCompleteSpriteFile(name, bytes),
  );
  return removed;
}
