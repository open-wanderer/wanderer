import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/list.dart';
import 'package:wanderer/models/viewer_block.dart';
import 'package:wanderer/util/moderation/blocked_content.dart';

void main() {
  group('blockedViewOf', () {
    const block = ViewerBlock(id: 'blk1', created: '2026-12-01 00:00:01.000Z');

    BlockedView view({
      ViewerBlock? viewerBlock = block,
      String? authorId = 'actor-bob',
      String? ownActorId = 'actor-me',
      bool isRevealed = false,
      bool isDownloaded = false,
    }) => blockedViewOf(
      viewerBlock: viewerBlock,
      authorId: authorId,
      ownActorId: ownActorId,
      isRevealed: isRevealed,
      isDownloaded: isDownloaded,
    );

    test('a record with the viewer\'s block gives the notice', () {
      expect(view(), BlockedView.notice);
    });

    test('a record without a block gives the content', () {
      expect(view(viewerBlock: null), BlockedView.content);
    });

    test('the own record gives the content', () {
      expect(view(authorId: 'actor-me'), BlockedView.content);
    });

    test('a downloaded trail gives the content', () {
      expect(view(isDownloaded: true), BlockedView.content);
    });

    test('content the viewer chose to see gives the content', () {
      expect(view(isRevealed: true), BlockedView.content);
    });

    test('a missing author id gives the content', () {
      expect(view(authorId: null), BlockedView.content);
      expect(view(authorId: ''), BlockedView.content);
    });
  });

  group('revealedActorIdOf', () {
    test('takes a string', () {
      expect(revealedActorIdOf('actor-bob'), 'actor-bob');
    });

    test('ignores anything else', () {
      expect(revealedActorIdOf(null), isNull);
      expect(revealedActorIdOf(42), isNull);
      expect(revealedActorIdOf(const {'actor': 'actor-bob'}), isNull);
      expect(revealedActorIdOf(['actor-bob']), isNull);
    });
  });

  group('revealedListOf', () {
    test('takes a list', () {
      const list = WandererList(id: 'list', name: 'list');

      expect(identical(revealedListOf(list), list), isTrue);
    });

    test('ignores anything else', () {
      expect(revealedListOf(null), isNull);
      expect(revealedListOf('actor-bob'), isNull);
      expect(revealedListOf(const {'id': 'list'}), isNull);
    });
  });
}
