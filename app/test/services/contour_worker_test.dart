import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/services/contour_worker.dart';
import 'package:wanderer/util/map/contour_tile.dart';

import '../support/elevation_fixture.dart';

void main() {
  final across = contourWindow((gx, gy) => 1000 + 2.0 * gx, 14, 0, 0);
  final down = contourWindow((gx, gy) => 2000 + 3.0 * gy, 14, 0, 0);
  Uint8List direct(Uint8List window) =>
      contourTile(window, zoom: 14, imperial: false);

  late ContourWorker worker;
  setUp(() => worker = ContourWorker());
  tearDown(() => worker.close());

  Future<Uint8List?> trace(Uint8List window) =>
      worker.trace(window, zoom: 14, imperial: false);

  test('two calls at once get their own results', () async {
    final results = await Future.wait([trace(across), trace(down)]);

    expect(results[0], direct(across));
    expect(results[1], direct(down));
    expect(results[0], isNot(results[1]));
  });

  test('wrong input gives null and the next call works', () async {
    expect(await trace(Uint8List(12)), isNull);
    expect(await trace(across), direct(across));
  });

  test('a killed isolate is replaced, three deaths switch it off', () async {
    // Big enough not to be done before the kill arrives.
    final big = contourWindow(
      (gx, gy) => 1000 + 200 * sin(gx / 7) * cos(gy / 9),
      12,
      0,
      0,
    );
    Isolate? previous;
    for (var death = 1; death <= 3; death++) {
      expect(await trace(across), direct(across), reason: 'before $death');
      final isolate = worker.isolate!;
      expect(isolate, isNot(same(previous)));
      previous = isolate;

      final pending = worker.trace(big, zoom: 12, imperial: false);
      isolate.kill(priority: Isolate.immediate);
      expect(await pending, isNull, reason: 'death $death');
    }

    expect(await trace(across), isNull);
    expect(worker.isolate, isNull);
  });

  test('a closed worker answers null', () async {
    expect(await trace(across), isNotNull);
    worker.close();
    expect(await trace(across), isNull);
  });
}
