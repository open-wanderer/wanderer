import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Source-level guards for the stored route line. There is no ObjectBox test
/// harness for plain `flutter test` (see `test/store/local_trail_store_test.dart`),
/// so the store-level behaviour is pinned the same way as in
/// `local_trail_scoping_gate_test.dart`.
void main() {
  final libDir = Directory('lib');

  String readCodeOnly(String path) {
    expect(
      libDir.existsSync(),
      isTrue,
      reason:
          'This test must be run with `flutter test`\'s working directory '
          'set to "app/" (e.g. "cd app && flutter test").',
    );
    final source = File(path).readAsStringSync();
    return source
        .split('\n')
        .where((line) => !RegExp(r'^\s*//').hasMatch(line))
        .join('\n');
  }

  String squash(String s) => s.replaceAll(RegExp(r'\s+'), ' ');

  group('stored polyline (write side)', () {
    test('fromModel copies the server polyline onto the row', () {
      final code = readCodeOnly('lib/entities/trail_entity.dart');

      expect(code.contains('entity.polyline = trail.polyline;'), isTrue);
    });

    test('the download service builds its row through fromModel', () {
      final code = readCodeOnly('lib/services/trail_download_service.dart');

      expect(
        code.contains('TrailEntity.fromModel(trail, store: _store)'),
        isTrue,
        reason:
            'The download path must keep storing the polyline by building '
            'the row with fromModel.',
      );
    });

    test('applyServerTrailToLibraryRow keeps the stored polyline when the '
        'answer has none', () {
      final code = squash(readCodeOnly('lib/store/local_trail_store.dart'));

      expect(code.contains('final incomingPolyline = trail.polyline;'), isTrue);
      expect(
        code.contains(
          'entity.polyline = (incomingPolyline != null && '
          'incomingPolyline.isNotEmpty) ? incomingPolyline : '
          'existing.polyline;',
        ),
        isTrue,
        reason:
            'An answer without a polyline must not blank a stored one, and an '
            'answer with one must replace it.',
      );
    });
  });

  group('objectbox model', () {
    test('lists one nullable string property named polyline and it is the '
        'last property id of TrailEntity', () {
      final model = jsonDecode(
        File('lib/objectbox-model.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final entities = (model['entities'] as List).cast<Map<String, dynamic>>();
      final trail = entities.singleWhere((e) => e['name'] == 'TrailEntity');
      final props = (trail['properties'] as List).cast<Map<String, dynamic>>();
      final matches = props.where((p) => p['name'] == 'polyline').toList();

      expect(matches, hasLength(1));
      expect(matches.single['type'], 9);
      expect(trail['lastPropertyId'], matches.single['id']);
    });
  });

  group('stored polyline (read side)', () {
    test('the seam reads one row by trail id and signed-in account', () {
      final code = squash(
        readCodeOnly('lib/provider/trail/trail_polyline_provider.dart'),
      );

      expect(code.contains('TrailEntity_.id.equals(trailId)'), isTrue);
      expect(
        code.contains('TrailEntity_.savedByUserIds.containsElement(accountId)'),
        isTrue,
      );
      expect(code.contains('currentAccountId(store)'), isTrue);
      expect(code.contains('if (accountId == null) return null;'), isTrue);
      expect(code.contains('.findFirst()'), isTrue);
      expect(
        code.contains('getAll()'),
        isFalse,
        reason: 'The unscoped box must never be read for a route line.',
      );
    });
  });
}
