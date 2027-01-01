/// A small reader for Mapbox Vector Tiles, written from the specification. It
/// shares nothing with the encoder it checks.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

class DecodedLayer {
  String name = '';
  int version = 0;
  int extent = 0;
  final List<DecodedFeature> features = [];
}

class DecodedFeature {
  int type = 0;
  final Map<String, Object> attributes = {};
  final List<List<Point<int>>> lines = [];
}

/// One line string of the `contour` layer.
typedef ContourLine = ({int ele, int rank, List<Point<int>> points});

/// Every line of a contour tile. A tile of zero bytes has none.
List<ContourLine> contourLines(Uint8List tile) => [
  for (final layer in decodeVectorTile(tile))
    for (final feature in layer.features)
      for (final points in feature.lines)
        (
          ele: feature.attributes['ele']! as int,
          rank: feature.attributes['rank']! as int,
          points: points,
        ),
];

List<DecodedLayer> decodeVectorTile(Uint8List tile) => [
  for (final field in _fields(tile))
    if (field.number == 3) _layer(field.bytes!),
];

DecodedLayer _layer(Uint8List bytes) {
  final layer = DecodedLayer();
  final keys = <String>[];
  final values = <Object>[];
  final features = <Uint8List>[];
  for (final field in _fields(bytes)) {
    switch (field.number) {
      case 1:
        layer.name = utf8.decode(field.bytes!);
      case 2:
        features.add(field.bytes!);
      case 3:
        keys.add(utf8.decode(field.bytes!));
      case 4:
        values.add(_value(field.bytes!));
      case 5:
        layer.extent = field.value!;
      case 15:
        layer.version = field.value!;
    }
  }
  for (final encoded in features) {
    final feature = DecodedFeature();
    for (final field in _fields(encoded)) {
      switch (field.number) {
        case 2:
          final tags = _packed(field.bytes!);
          for (var i = 0; i < tags.length; i += 2) {
            feature.attributes[keys[tags[i]]] = values[tags[i + 1]];
          }
        case 3:
          feature.type = field.value!;
        case 4:
          feature.lines.addAll(_geometry(_packed(field.bytes!)));
      }
    }
    layer.features.add(feature);
  }
  return layer;
}

Object _value(Uint8List bytes) {
  final field = _fields(bytes).single;
  return switch (field.number) {
    1 => utf8.decode(field.bytes!),
    4 || 5 => field.value!,
    6 => _signed(field.value!),
    7 => field.value! != 0,
    _ => throw FormatException('value type ${field.number}'),
  };
}

List<List<Point<int>>> _geometry(List<int> commands) {
  final lines = <List<Point<int>>>[];
  var x = 0;
  var y = 0;
  var i = 0;
  while (i < commands.length) {
    final command = commands[i] & 7;
    final count = commands[i] >> 3;
    i++;
    if (command != 1 && command != 2) {
      throw FormatException('command $command in a line');
    }
    for (var n = 0; n < count; n++) {
      x += _signed(commands[i++]);
      y += _signed(commands[i++]);
      if (command == 1) lines.add([]);
      lines.last.add(Point(x, y));
    }
  }
  return lines;
}

int _signed(int value) => (value >> 1) ^ -(value & 1);

typedef _Field = ({int number, int? value, Uint8List? bytes});

List<_Field> _fields(Uint8List bytes) {
  final fields = <_Field>[];
  var offset = 0;
  int varint() {
    var result = 0;
    var shift = 0;
    while (true) {
      final byte = bytes[offset++];
      result |= (byte & 0x7f) << shift;
      if (byte < 0x80) return result;
      shift += 7;
    }
  }

  while (offset < bytes.length) {
    final key = varint();
    switch (key & 7) {
      case 0:
        fields.add((number: key >> 3, value: varint(), bytes: null));
      case 2:
        final length = varint();
        fields.add((
          number: key >> 3,
          value: null,
          bytes: Uint8List.sublistView(bytes, offset, offset + length),
        ));
        offset += length;
      default:
        throw FormatException('wire type ${key & 7}');
    }
  }
  return fields;
}

List<int> _packed(Uint8List bytes) {
  final values = <int>[];
  var result = 0;
  var shift = 0;
  for (final byte in bytes) {
    result |= (byte & 0x7f) << shift;
    if (byte < 0x80) {
      values.add(result);
      result = 0;
      shift = 0;
    } else {
      shift += 7;
    }
  }
  return values;
}
