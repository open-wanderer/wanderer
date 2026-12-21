import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/blocked_user.dart';
import 'package:wanderer/models/global_search_models.dart';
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
}
