import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/list.dart';

void main() {
  final list = WandererList.fromJson({
    'id': 'l1',
    'name': 'List',
    'author': 'author',
    'expand': {
      'list_share_via_list': [
        {'id': 's1', 'actor': 'editor', 'list': 'l1', 'permission': 'edit'},
        {'id': 's2', 'actor': 'viewer', 'list': 'l1', 'permission': 'view'},
      ],
    },
  });

  test('the author and those with edit rights can edit', () {
    expect(list.canEdit('author'), isTrue);
    expect(list.canEdit('editor'), isTrue);
    expect(list.canEdit('viewer'), isFalse);
    expect(list.canEdit('stranger'), isFalse);
    expect(list.canEdit(null), isFalse);
  });

  test('only the author counts as author', () {
    expect(list.isAuthor('author'), isTrue);
    expect(list.isAuthor('editor'), isFalse);
    expect(list.isAuthor(null), isFalse);
  });
}
