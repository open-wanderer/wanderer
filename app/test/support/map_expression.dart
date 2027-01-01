/// Reads the few style expressions the contour layers use, as the map does.
library;

/// The value of [expression] at [zoom] for a feature with [properties].
Object? evaluate(
  Object? expression, {
  required double zoom,
  Map<String, Object> properties = const {},
}) {
  Object? value(Object? of) => evaluate(of, zoom: zoom, properties: properties);

  if (expression is! List) return expression;
  switch (expression.first) {
    case 'get':
      return properties[expression[1]];
    case 'literal':
      return expression[1];
    case 'to-string':
      return '${value(expression[1])}';
    case 'match':
      final input = value(expression[1]);
      for (var i = 2; i + 1 < expression.length; i += 2) {
        final label = expression[i];
        final matches = label is List ? label.contains(input) : label == input;
        if (matches) return value(expression[i + 1]);
      }
      return value(expression.last);
    case 'interpolate':
      if ('${expression[1]}' != '[linear]' || '${expression[2]}' != '[zoom]') {
        throw UnsupportedError('only linear over zoom: $expression');
      }
      final stops = [
        for (var i = 3; i < expression.length; i += 2)
          (zoom: expression[i] as num, output: expression[i + 1] as Object?),
      ];
      if (zoom <= stops.first.zoom) return value(stops.first.output);
      for (var i = 1; i < stops.length; i++) {
        final from = stops[i - 1], to = stops[i];
        if (zoom > to.zoom) continue;
        final t = (zoom - from.zoom) / (to.zoom - from.zoom);
        final start = value(from.output)! as num;
        final end = value(to.output)! as num;
        return start + (end - start) * t;
      }
      return value(stops.last.output);
    default:
      throw UnsupportedError('${expression.first}');
  }
}
