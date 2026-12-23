import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/global_search_models.dart';
import 'package:wanderer/util/trail/map_selection_guard.dart';

import '../../provider/moderation/moderation_test_server.dart';

AsyncValue<List<TrailSearchResult>> _answer(List<String> ids) => AsyncData([
  for (final id in ids)
    TrailSearchResult.fromJson(TestTrail(id, 'actor-eve').toSearchHit()),
]);

void main() {
  late MapSelectionGuard guard;

  setUp(() => guard = MapSelectionGuard());

  test('keeps a selection that the answer still holds', () {
    guard.arm();

    expect(guard.dropsSelection(_answer(['a', 'b']), 'a'), isFalse);
  });

  test('drops a selection that the answer left out', () {
    guard.arm();

    expect(guard.dropsSelection(_answer(['b']), 'a'), isTrue);
  });

  test('waits for the answer while the search is loading', () {
    guard.arm();

    expect(guard.dropsSelection(const AsyncLoading(), 'a'), isFalse);
    expect(guard.dropsSelection(_answer(['b']), 'a'), isTrue);
  });

  test('keeps the selection when the search failed', () {
    guard.arm();

    expect(
      guard.dropsSelection(AsyncError(Exception('x'), StackTrace.empty), 'a'),
      isFalse,
    );
    expect(guard.dropsSelection(_answer(['b']), 'a'), isFalse);
  });

  test('judges only the first answer after the refresh signal', () {
    guard.arm();
    guard.dropsSelection(_answer(['a']), 'a');

    expect(guard.dropsSelection(_answer(['b']), 'a'), isFalse);
  });

  test('keeps a selection that moved out of the bounds without a signal', () {
    expect(guard.dropsSelection(_answer(['b']), 'a'), isFalse);
  });

  test('has nothing to drop without a selection', () {
    guard.arm();

    expect(guard.dropsSelection(_answer(['b']), null), isFalse);
  });
}
