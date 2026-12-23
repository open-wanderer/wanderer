import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/blocked_user.dart';
import 'package:wanderer/provider/moderation/block_set_change.dart';
import 'package:wanderer/provider/moderation/blocked_users_provider.dart';

void main() {
  group('blockSetChange', () {
    BlockedUsersState state(
      Set<String> ids, {
      String? account = 'user-me',
      bool loading = false,
    }) => BlockedUsersState(
      accountId: account,
      isLoading: loading,
      byActorId: {
        for (final id in ids) id: BlockedUser(blockId: 'b$id', actorId: id),
      },
    );

    test('reports who was added and who was removed', () {
      final change = blockSetChange(state({'a', 'b'}), state({'b', 'c'}))!;

      expect(change.added, {'c'});
      expect(change.removed, {'a'});
    });

    test('is null without a previous state or a difference', () {
      expect(blockSetChange(null, state({'a'})), isNull);
      expect(blockSetChange(state({'a'}), state({'a'})), isNull);
    });

    test('is null for an account change and for the end of the first load', () {
      expect(
        blockSetChange(state({'a'}), state({'b'}, account: 'user-other')),
        isNull,
      );
      expect(blockSetChange(state({}, loading: true), state({'a'})), isNull);
      expect(
        blockSetChange(state({}, loading: true), state({'a'}, loading: true)),
        isNotNull,
      );
    });
  });
}
