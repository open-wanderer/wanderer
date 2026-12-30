import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/util/list/hidden_trails.dart';

void main() {
  List<String> merge(List<String> visible) => mergeHiddenTrails(
    original: ['h1', 'a', 'h2', 'h3', 'b', 'c'],
    hidden: {'h1', 'h2', 'h3'},
    visible: visible,
  );

  test('finds the trails that were not expanded', () {
    expect(hiddenTrailIds(['a', 'h', 'b'], ['a', 'b']), {'h'});
  });

  test('restores the original order when nothing moved', () {
    expect(merge(['a', 'b', 'c']), ['h1', 'a', 'h2', 'h3', 'b', 'c']);
  });

  test('hidden trails follow the trail they were behind', () {
    expect(merge(['b', 'c', 'a']), ['h1', 'b', 'c', 'a', 'h2', 'h3']);
  });

  test('hidden trails survive the removal of every visible one', () {
    expect(merge(['b', 'new']), ['h1', 'h2', 'h3', 'b', 'new']);
    expect(merge([]), ['h1', 'h2', 'h3']);
  });
}
