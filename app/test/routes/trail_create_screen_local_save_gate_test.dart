import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Low-cost structural guards for the local-first boundary. The held upload,
/// stale editor and late-route-change cases are covered with real HTTP and
/// ObjectBox by trail_photo_rehydration_test.dart.
void main() {
  final source = File('lib/routes/trail_create_screen.dart')
      .readAsLinesSync()
      .where((line) => !line.trimLeft().startsWith('//'))
      .join('\n');

  String body(String signature) {
    final start = source.indexOf(signature);
    expect(start, isNonNegative, reason: signature);
    final end = source.indexOf('\n  }\n', start);
    expect(end, greaterThan(start), reason: signature);
    return source.substring(start, end);
  }

  test('captured waypoints never mint time-derived server IDs', () {
    expect(source, isNot(contains('microsecondsSinceEpoch')));
    final constructors = RegExp(r'\bWaypoint\(').allMatches(source);
    expect(constructors, hasLength(2));
    for (final match in constructors) {
      expect(source.substring(match.end), matches(RegExp(r"^\s*id:\s*'',")));
    }
  });

  test(
    'the editor routes on the current physical capture, not its stale model',
    () {
      final submit = body('Future<void> _submitTrail(');
      expect(
        submit,
        matches(
          RegExp(
            r'current\s*=\s*key == null \? null : _currentCapture\(key\);'
            r'[\s\S]*resolveLocalSaveModeForRow\([\s\S]*persisted:\s*current\?\.toModel',
          ),
        ),
      );
    },
  );

  test('the local-first path has no direct network mutation or fallback', () {
    final local = body('Future<void> _saveLocally(');
    expect(local, isNot(contains('trailSaveProvider')));
    expect(local, isNot(contains('_saveViaNetwork(')));
    expect(local, isNot(contains('_prepareNetworkSave(')));
    expect(local, contains('trailLocalPhotos: photoCopy.trailPhotos'));
    expect(
      local,
      matches(
        RegExp(
          r'if \(outcome != LocalUpdateOutcome\.updated\) \{[\s\S]*?return;',
        ),
      ),
    );
  });

  test(
    'first local save publishes the ID only after the new row is written',
    () {
      final local = body('Future<void> _saveLocally(');
      expect(
        local,
        matches(
          RegExp(
            r'saveNewLocalTrail\([\s\S]*?\);\s*committed = true;\s*_localId = localId;',
          ),
        ),
      );
    },
  );

  test(
    'network save refuses blank and local-sentinel targets before the provider',
    () {
      final network = body('Future<void> _saveViaNetwork(');
      expect(
        network,
        matches(
          RegExp(
            r'if \(!trailHasServerId\(draft\.id\) \|\| isLocalId\(draft\.id\)\) \{'
            r'\s*_saveError\(l10n\.trail_save_unproven_capture\);\s*return;'
            r'[\s\S]*trailSaveProvider\.notifier',
          ),
        ),
      );
    },
  );

  test('a successful local save invalidates the own-trails list', () {
    expect(
      body('Future<void> _finishLocalSave('),
      contains('_invalidateOwnTrailsList()'),
    );
  });

  test('a successful network save reconciles before invalidating the own-trails list', () {
    final network = body('Future<void> _saveViaNetwork(');
    expect(
      network,
      matches(
        RegExp(
          r'onCaptureMetadataAccepted:[\s\S]*applyNetworkEditToLocalRow\('
          r'[\s\S]*_invalidateOwnTrailsList\(\)',
        ),
      ),
    );
  });

  test('list refresh keeps both the library and the owner profile current', () {
    final invalidate = body('void _invalidateOwnTrailsList()');
    expect(invalidate, contains('invalidate(trailLibraryProvider)'));
    expect(invalidate, contains('invalidate(profileTrailsProvider('));
  });
}
