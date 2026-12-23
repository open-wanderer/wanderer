import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/blocked_user.dart';
import 'package:wanderer/models/global_search_models.dart';
import 'package:wanderer/models/list.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/viewer_block.dart';
import 'package:wanderer/models/search_history_item.dart';
import 'package:wanderer/provider/moderation/blocked_users_provider.dart';
import 'package:wanderer/util/moderation/blocked_content.dart';

class _Item {
  const _Item(this.name, this.author);

  final String name;
  final String? author;
}

BlockedUsersState _blocks(Iterable<String> actorIds) => BlockedUsersState(
  accountId: 'user-me',
  byActorId: {
    for (final id in actorIds)
      id: BlockedUser(
        blockId: 'block-$id',
        actorId: id,
        preferredUsername: 'bob',
        domain: 'other.example',
      ),
  },
);

TrailSearchResult _trail(String id, String author) => TrailSearchResult(
  id: id,
  author: author,
  authorName: 'bob',
  authorAvatar: '',
  name: id,
  description: '',
  location: '',
  distance: 1000,
  elevationGain: 0,
  elevationLoss: 0,
  duration: 0,
  completed: false,
  date: 0,
  created: 0,
  public: true,
  thumbnail: '',
  likeCount: 0,
  gpx: '',
  geo: const GeoLocation(lat: 0, lng: 0),
);

ListSearchResult _list(String id, String author) => ListSearchResult(
  id: id,
  author: author,
  authorName: 'bob',
  authorAvatar: '',
  name: id,
  description: '',
  elevationGain: 0,
  elevationLoss: 0,
  distance: 0,
  duration: 0,
  public: true,
  trails: 0,
);

void main() {
  String? authorOf(_Item item) => item.author;
  List<String> names(List<_Item> items) => [for (final i in items) i.name];

  group('withoutBlockedAuthors', () {
    const items = [
      _Item('mine', null),
      _Item('empty', ''),
      _Item('unknown', 'actor-eve'),
      _Item('blocked', 'actor-bob'),
    ];

    test('keeps items without an author id or by an unknown author', () {
      final result = withoutBlockedAuthors(
        items,
        _blocks(['actor-bob']),
        authorOf,
      );

      expect(names(result), ['mine', 'empty', 'unknown']);
    });

    test('matches by actor id, not by name or handle text', () {
      final result = withoutBlockedAuthors(
        const [_Item('same name elsewhere', 'actor-bob-on-another-server')],
        _blocks(['actor-bob']),
        authorOf,
      );

      expect(names(result), ['same name elsewhere']);
    });

    test('returns the given list for an empty set', () {
      final result = withoutBlockedAuthors(items, _blocks([]), authorOf);

      expect(identical(result, items), isTrue);
    });

    test('returns an empty list when every item is dropped', () {
      final result = withoutBlockedAuthors(
        const [_Item('a', 'actor-bob'), _Item('b', 'actor-bob')],
        _blocks(['actor-bob']),
        authorOf,
      );

      expect(result, isEmpty);
    });

    test('keeps the revealed author', () {
      final result = withoutBlockedAuthors(
        items,
        _blocks(['actor-bob', 'actor-eve']),
        authorOf,
        revealedAuthorId: 'actor-bob',
      );

      expect(names(result), ['mine', 'empty', 'blocked']);
    });
  });

  group('historyWithoutBlocked', () {
    const location = LocationSearchResult(
      name: 'Zugspitze',
      description: '',
      lat: 47.4,
      lon: 10.9,
      category: 'natural',
      type: 'peak',
    );
    ActorSearchResult actor(String id) =>
        ActorSearchResult(id: id, preferredUsername: id, iri: 'https://x/$id');

    test('drops trails, lists and users of blocked authors, in order', () {
      final history = <SearchHistoryItem>[
        TrailHistoryItem(_trail('t-bob', 'actor-bob')),
        const LocationHistoryItem(location),
        ListHistoryItem(_list('l-bob', 'actor-bob')),
        TrailHistoryItem(_trail('t-eve', 'actor-eve')),
        ActorHistoryItem(actor('actor-bob')),
        ActorHistoryItem(actor('actor-eve')),
        ListHistoryItem(_list('l-eve', 'actor-eve')),
      ];

      final result = historyWithoutBlocked(history, _blocks(['actor-bob']));

      expect(
        [for (final i in result) i.key],
        [
          'location:Zugspitze@47.40000,10.90000',
          'trail:t-eve',
          'actor:https://x/actor-eve',
          'list:l-eve',
        ],
      );
      expect(history, hasLength(7));
    });

    test('returns the given history for an empty set', () {
      final history = <SearchHistoryItem>[
        TrailHistoryItem(_trail('t-bob', 'actor-bob')),
      ];

      expect(
        identical(historyWithoutBlocked(history, _blocks([])), history),
        isTrue,
      );
    });
  });

  group('showsBlockedNotice', () {
    BlockedView view({
      BlockedUsersState? blocks,
      String? authorId = 'actor-bob',
      String? ownActorId = 'actor-me',
      bool isRevealed = false,
      bool isDownloaded = false,
    }) => showsBlockedNotice(
      blocks: blocks ?? _blocks(['actor-bob']),
      authorId: authorId,
      ownActorId: ownActorId,
      isRevealed: isRevealed,
      isDownloaded: isDownloaded,
    );

    BlockedUsersState loading(Iterable<String> ids) => BlockedUsersState(
      accountId: 'user-me',
      byActorId: _blocks(ids).byActorId,
      isLoading: true,
    );

    test('an author in the set gives the notice', () {
      expect(view(), BlockedView.notice);
    });

    test('an author outside the set gives the content', () {
      expect(view(authorId: 'actor-eve'), BlockedView.content);
    });

    test('the signed-in user gives the content, also while loading', () {
      expect(
        view(authorId: 'actor-me', blocks: _blocks(['actor-me'])),
        BlockedView.content,
      );
      expect(
        view(authorId: 'actor-me', blocks: loading([])),
        BlockedView.content,
      );
    });

    test('a set that is loading gives waiting', () {
      expect(view(blocks: loading([])), BlockedView.waiting);
      expect(view(blocks: loading(['actor-bob'])), BlockedView.waiting);
    });

    test('content the viewer chose to see gives the content', () {
      expect(view(isRevealed: true), BlockedView.content);
    });

    test('a downloaded trail gives the content, also while loading', () {
      expect(view(isDownloaded: true), BlockedView.content);
      expect(
        view(isDownloaded: true, blocks: loading([])),
        BlockedView.content,
      );
    });

    test('a missing author id gives the content', () {
      expect(view(authorId: null), BlockedView.content);
      expect(view(authorId: ''), BlockedView.content);
      expect(view(authorId: null, blocks: loading([])), BlockedView.content);
    });

    test('a signed-out viewer with an empty set gives the content', () {
      expect(
        view(
          blocks: const BlockedUsersState(accountId: null),
          ownActorId: null,
        ),
        BlockedView.content,
      );
    });
  });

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

    test('never waits', () {
      for (final viewerBlock in [block, null]) {
        for (final downloaded in [true, false]) {
          expect(
            view(viewerBlock: viewerBlock, isDownloaded: downloaded),
            isNot(BlockedView.waiting),
          );
        }
      }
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

  group('listWithoutBlocked', () {
    Trail trail(String id, String author) => Trail(
      id: id,
      name: id,
      author: author,
      distance: 1000,
      elevationGain: 100,
      elevationLoss: 50,
      created: DateTime(2024),
      updated: DateTime(2024),
    );

    WandererList list() => WandererList(
      id: 'list',
      name: 'list',
      author: 'actor-me',
      trails: const ['t_bob', 't_eve', 't_carol'],
      expand: ListExpand(
        trails: [
          trail('t_bob', 'actor-bob'),
          trail('t_eve', 'actor-eve'),
          trail('t_carol', 'actor-carol'),
        ],
      ),
    );

    test('drops the trails of blocked authors and the totals follow', () {
      final shown = listWithoutBlocked(list(), _blocks(['actor-bob']));

      expect(shown.expand!.trails!.map((t) => t.id), ['t_eve', 't_carol']);
      expect(shown.trailCount, 2);
      expect(shown.distance, 2000);
      expect(shown.elevationGain, 200);
      expect(shown.elevationLoss, 100);
    });

    test('leaves the raw trail ids alone', () {
      final shown = listWithoutBlocked(list(), _blocks(['actor-bob']));

      expect(shown.trails, ['t_bob', 't_eve', 't_carol']);
    });

    test('keeps the trails of the revealed author', () {
      final shown = listWithoutBlocked(
        list(),
        _blocks(['actor-bob', 'actor-carol']),
        revealedAuthorId: 'actor-bob',
      );

      expect(shown.expand!.trails!.map((t) => t.id), ['t_bob', 't_eve']);
    });

    test('returns the same list when nothing is blocked or removed', () {
      final original = list();

      expect(
        identical(listWithoutBlocked(original, _blocks([])), original),
        isTrue,
      );
      expect(
        identical(
          listWithoutBlocked(original, _blocks(['actor-zed'])),
          original,
        ),
        isTrue,
      );
    });

    test('leaves a list without expanded trails as it is', () {
      const bare = WandererList(id: 'bare', name: 'bare');

      expect(
        identical(listWithoutBlocked(bare, _blocks(['actor-bob'])), bare),
        isTrue,
      );
    });

    test('can leave a list with no trail', () {
      final shown = listWithoutBlocked(
        list(),
        _blocks(['actor-bob', 'actor-eve', 'actor-carol']),
      );

      expect(shown.trailCount, 0);
      expect(shown.distance, 0);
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
