import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/models/blocked_user.dart';
import 'package:wanderer/provider/moderation/blocked_users_provider.dart';
import 'package:wanderer/services/block_service.dart';

/// A request the server received.
class LoggedRequest {
  final String method;

  /// The path below `/api/v1`, for example `/block/abc`.
  final String path;
  final Map<String, dynamic> query;
  final Object? body;

  const LoggedRequest(this.method, this.path, this.query, this.body);

  @override
  String toString() => '$method $path';
}

/// A user of the fake server.
class TestActor {
  final String id;
  final String preferredUsername;
  final String? domain;
  final String username;
  final String? summary;
  final String? icon;

  /// `person` or `instance`; left out of the record when null.
  final String? actorType;

  /// Whether the record is the partial one the server sends for a suspended
  /// user, without collection, dates and user.
  final bool suspended;

  const TestActor({
    required this.id,
    required this.preferredUsername,
    this.domain,
    String? username,
    this.summary,
    this.icon,
    this.actorType,
    this.suspended = false,
  }) : username = username ?? preferredUsername;

  String get handle =>
      domain == null ? '@$preferredUsername' : '@$preferredUsername@$domain';

  Map<String, dynamic> toJson() => suspended ? _partialJson() : _fullJson();

  Map<String, dynamic> _partialJson() => {
    'id': id,
    'username': username,
    'preferred_username': preferredUsername,
    'domain': ?domain,
    'icon': ?icon,
    'actor_type': ?actorType,
    'iri': 'https://${domain ?? 'example.test'}/u/$preferredUsername',
    'inbox': 'https://${domain ?? 'example.test'}/u/$preferredUsername/inbox',
    'is_local': domain == null,
    'public_key': '',
    'last_fetched': '',
    'suspended': true,
  };

  Map<String, dynamic> _fullJson() => {
    'id': id,
    'collectionId': 'activitypub_actors',
    'collectionName': 'activitypub_actors',
    'created': '2024-01-01 00:00:00.000Z',
    'updated': '2024-01-01 00:00:00.000Z',
    'username': username,
    'preferred_username': preferredUsername,
    'domain': ?domain,
    'summary': ?summary,
    'icon': ?icon,
    'actor_type': ?actorType,
    'follower_count': 0,
    'following_count': 0,
    'iri': 'https://${domain ?? 'example.test'}/u/$preferredUsername',
    'inbox': 'https://${domain ?? 'example.test'}/u/$preferredUsername/inbox',
    'is_local': domain == null,
    'public_key': 'key',
    'last_fetched': '2024-01-01 00:00:00.000Z',
    'user': 'user-$preferredUsername',
  };

  Actor toActor() => Actor.fromJson(_fullJson());
}

/// A trail the fake search returns.
class TestTrail {
  final String id;
  final String author;

  const TestTrail(this.id, this.author);

  /// The trail as a record of the trails collection, with a position so a
  /// map can place it.
  Map<String, dynamic> toRecord() => {
    'id': id,
    'author': author,
    'name': id,
    'description': '',
    'public': true,
    'distance': 1000.0,
    'elevation_gain': 100.0,
    'elevation_loss': 100.0,
    'duration': 3600.0,
    'lat': 47.0,
    'lon': 11.0,
    'min_lat': 46.9,
    'max_lat': 47.1,
    'min_lon': 10.9,
    'max_lon': 11.1,
    'created': '2024-01-01 00:00:00.000Z',
    'updated': '2024-01-01 00:00:00.000Z',
  };

  Map<String, dynamic> toSearchHit() => {
    'id': id,
    'author': author,
    'author_name': 'author',
    'author_avatar': '',
    'name': id,
    'description': '',
    'location': '',
    'distance': 1000.0,
    'elevation_gain': 100.0,
    'elevation_loss': 100.0,
    'duration': 3600.0,
    'difficulty': 0,
    'completed': false,
    'date': 0,
    'created': 0,
    'public': true,
    'thumbnail': '',
    'like_count': 0,
    'gpx': '',
    '_geo': {'lat': 47.0, 'lng': 11.0},
  };
}

/// A list the fake search returns.
class TestList {
  final String id;
  final String author;

  /// Ids of the trails in the list, for the list detail request.
  final List<String> trailIds;

  const TestList(this.id, this.author, {this.trailIds = const []});

  Map<String, dynamic> toSearchHit() => {
    'id': id,
    'author': author,
    'author_name': 'author',
    'author_avatar': '',
    'name': id,
    'description': '',
    'elevation_gain': 100.0,
    'elevation_loss': 100.0,
    'distance': 1000.0,
    'duration': 3600.0,
    'public': true,
    'trails': 1,
  };
}

/// A comment on a trail the fake server returns.
class TestComment {
  final String id;
  final String trailId;
  final String author;
  final String text;

  const TestComment(this.id, this.trailId, this.author, [this.text = 'text']);

  Map<String, dynamic> toRecord(TestActor? actor) => {
    'id': id,
    'text': text,
    'author': author,
    'trail': trailId,
    'created': '2024-01-01 00:00:00.000Z',
    'updated': '2024-01-01 00:00:00.000Z',
    if (actor != null) 'expand': {'author': actor.toJson()},
  };
}

/// A summit log the fake server returns.
class TestSummitLog {
  final String id;
  final String trailId;
  final String author;
  final String text;

  /// Name of the GPX file the log carries, or null for none.
  final String? gpx;

  const TestSummitLog(
    this.id,
    this.trailId,
    this.author, {
    this.text = 'text',
    this.gpx,
  });

  Map<String, dynamic> toRecord(TestActor? actor) => {
    'id': id,
    'date': '2024-05-01',
    'collectionId': 'summit_logs',
    'collectionName': 'summit_logs',
    'text': text,
    'author': author,
    'trail': trailId,
    'gpx': ?gpx,
    if (gpx != null) 'file_has_elevation': true,
    'created': '2024-01-01 00:00:00.000Z',
    'updated': '2024-01-01 00:00:00.000Z',
    if (actor != null) 'expand': {'author': actor.toJson()},
  };
}

class _Block {
  final String id;
  final String blocked;
  final String created;

  const _Block(this.id, this.blocked, this.created);
}

class _Override {
  final int status;
  final Object? body;
  const _Override(this.status, this.body);
}

/// A stateful stand-in for the endpoints the moderation code calls. It
/// answers with the shapes the real server produces and keeps the blocks per
/// account, so a block sent in a test shows up in the next list.
///
/// The account that sends the requests is [account]; change it to act as
/// another user.
class ModerationTestServer implements HttpClientAdapter {
  ModerationTestServer({this.account = 'user-me'});

  String account;

  final Map<String, TestActor> actors = {};
  final List<TestTrail> trails = [];
  final List<TestList> lists = [];
  final List<TestComment> comments = [];
  final List<TestSummitLog> summitLogs = [];

  /// Ids of the actors the user search finds.
  final List<String> searchableActorIds = [];

  /// How many lists one page of the list search holds. Null puts all of them
  /// on one page.
  int? listPageSize;

  /// How many items one page of a profile's feed, lists or trails holds. Null
  /// puts all of them on one page.
  int? profilePageSize;

  /// How many actors one page of a follower or following list holds.
  int followsPageSize = 20;

  final Map<String, List<String>> _follows = {};

  /// The server `GET /report/forward` names for a record, keyed `kind|id`. A
  /// record without an entry can't be forwarded.
  final Map<String, String> forwardHosts = {};

  final Set<String> _reported = {};

  /// The requests the client gave up on before they were answered.
  final List<String> cancelled = [];

  /// Makes the actors [actorIds] the followers (or, for [type] `following`,
  /// the followed users) of the profile [handle]. The server leaves blocked
  /// actors out of the answer.
  void setFollows(String handle, String type, List<String> actorIds) =>
      _follows['$handle|$type'] = actorIds;

  /// Every request in the order it arrived.
  final List<LoggedRequest> requests = [];

  final Map<String, List<_Block>> _blocks = {};
  final Map<String, _Override> _overrides = {};
  final Map<String, Completer<void>> _holds = {};
  final Map<String, Completer<void>> _holdsAfterAnswer = {};
  int _blockCounter = 0;

  /// The requests of [method] whose path starts with [pathPrefix].
  List<LoggedRequest> requestsOf(String method, String pathPrefix) => [
    for (final r in requests)
      if (r.method == method && r.path.startsWith(pathPrefix)) r,
  ];

  void addActor(TestActor actor) => actors[actor.id] = actor;

  /// The actor ids [account] has blocked.
  Set<String> blockedBy(String account) => {
    for (final b in _blocks[account] ?? const <_Block>[]) b.blocked,
  };

  /// Records that [forAccount] blocked [actorId], at [created] when given
  /// (`2026-12-01 00:00:05.000Z`) and else after every earlier block.
  void blockFor(String forAccount, String actorId, {String? created}) =>
      _addBlock(forAccount, actorId, created: created);

  /// Records that [forAccount] no longer blocks [actorId].
  void unblockFor(String forAccount, String actorId) =>
      _blocks[forAccount]?.removeWhere((b) => b.blocked == actorId);

  /// Puts [count] blocks into [forAccount], each on an actor of its own. The
  /// later the block, the later its `created` value.
  void seedBlocks(String forAccount, int count) {
    for (var i = 0; i < count; i++) {
      final actor = TestActor(
        id: 'seed${(actors.length).toString().padLeft(9, '0')}x',
        preferredUsername: 'seed$i',
        domain: 'seed.example',
      );
      addActor(actor);
      _addBlock(forAccount, actor.id);
    }
  }

  /// Answers [method] [path] with [status] and [body] until
  /// [clearOverrides] is called. [path] is matched as a prefix.
  void respondWith(String method, String path, int status, [Object? body]) {
    _overrides['$method $path'] = _Override(status, body);
  }

  void clearOverrides() => _overrides.clear();

  /// Keeps the answer to [method] [path] back until the returned completer is
  /// completed. Matched as a prefix.
  Completer<void> hold(String method, String path) =>
      _holds['$method $path'] = Completer<void>();

  /// Like [hold], but the answer is worked out when the request arrives and
  /// only delivered once the returned completer is completed, so it can be
  /// older than the state it arrives in.
  Completer<void> holdAnswer(String method, String path) =>
      _holdsAfterAnswer['$method $path'] = Completer<void>();

  String _newBlockId() => 'blk${(++_blockCounter).toString().padLeft(12, '0')}';

  String _stamp(int n) {
    final t = DateTime.utc(2026, 12, 1).add(Duration(seconds: n));
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}:${two(t.second)}.000Z';
  }

  _Block _addBlock(String forAccount, String actorId, {String? created}) {
    final list = _blocks.putIfAbsent(forAccount, () => []);
    final existing = list.where((b) => b.blocked == actorId).firstOrNull;
    if (existing != null) return existing;
    final block = _Block(
      _newBlockId(),
      actorId,
      created ?? _stamp(_blockCounter + 1),
    );
    list.add(block);
    return block;
  }

  static final _cursor = RegExp(
    r'created < "([^"]+)" \|\| \(created = "[^"]+" && id < "([^"]+)"\)',
  );

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path.replaceFirst(RegExp(r'^.*?/api/v1'), '');
    final method = options.method;
    final who = account;
    requests.add(
      LoggedRequest(method, path, options.uri.queryParameters, options.data),
    );
    cancelFuture?.then((_) => cancelled.add('$method $path'));

    for (final entry in _holds.entries.toList()) {
      if ('$method $path'.startsWith(entry.key)) {
        await entry.value.future;
        _holds.remove(entry.key);
      }
    }

    for (final entry in _overrides.entries) {
      if ('$method $path'.startsWith(entry.key)) {
        return _json(entry.value.body ?? {}, entry.value.status);
      }
    }

    final answer = _route(who, method, path, options);
    for (final entry in _holdsAfterAnswer.entries.toList()) {
      if ('$method $path'.startsWith(entry.key)) {
        await entry.value.future;
      }
    }
    return answer;
  }

  ResponseBody _route(
    String who,
    String method,
    String path,
    RequestOptions options,
  ) {
    final query = options.uri.queryParameters;

    if (method == 'GET' && path == '/block') return _listBlocks(who, query);

    if (method == 'PUT' && path == '/block') {
      final data = options.data;
      final actorId = data is Map ? data['blocked'] as String? : null;
      if (actorId == null) return _json({}, 400);
      if (_blocks[who]?.length == kMaxBlocks &&
          !blockedBy(who).contains(actorId)) {
        return _json({
          'status': 400,
          'message': 'Failed to create record.',
          'data': {
            'blocked': {'code': 'block_limit', 'message': 'limit reached'},
          },
        }, 400);
      }
      final block = _addBlock(who, actorId);
      return _json({
        'id': block.id,
        'blocked': block.blocked,
        'blocker': who,
        'created': block.created,
      });
    }

    if (method == 'DELETE' && path.startsWith('/block/')) {
      final id = path.substring('/block/'.length);
      final list = _blocks[who] ?? [];
      final before = list.length;
      list.removeWhere((b) => b.id == id);
      if (list.length == before) return _json({}, 404);
      return _json({'acknowledged': true});
    }

    if (method == 'GET' && path.startsWith('/profile/')) {
      final rest = path.substring('/profile/'.length);
      final parts = rest.split('/');
      final actor = actors.values
          .where((a) => a.handle == Uri.decodeComponent(parts.first))
          .firstOrNull;
      if (actor == null) return _json({}, 404);
      if (parts.length == 1) {
        return _json({
          'profile': {'suspended': actor.suspended},
          'actor': {
            ...actor.toJson(),
            if (!actor.suspended) 'viewer_block': ?_viewerBlock(who, actor.id),
          },
        });
      }
      if (parts[1] == 'follows') {
        return _listFollows(who, actor.handle, options.uri.queryParameters);
      }
      if (parts[1] == 'feed') return _profileFeed(who, actor, query);
    }

    if (method == 'POST' &&
        path.startsWith('/profile/') &&
        (path.endsWith('/lists') || path.endsWith('/trails'))) {
      final parts = path.substring('/profile/'.length).split('/');
      final actor = actors.values
          .where((a) => a.handle == Uri.decodeComponent(parts.first))
          .firstOrNull;
      if (actor == null) return _json({}, 404);
      return _profileHits(who, actor, parts[1], query, options.data);
    }

    if (method == 'GET' && path.startsWith('/list/')) {
      return _listDetail(who, path.substring('/list/'.length), query);
    }

    if (method == 'GET' && RegExp(r'^/trail/[^/]+/comment$').hasMatch(path)) {
      return _comments(who, path.split('/')[2], query);
    }

    if (method == 'PUT' && path == '/trail-like') return _json({});

    if (method == 'GET' && path == '/report/forward') {
      return _json({
        'host': forwardHosts['${query['kind']}|${query['id']}'] ?? '',
      });
    }

    if (method == 'PUT' && path == '/report/form') return _report(who, options);

    if (method == 'GET' && path == '/summit-log') {
      return _summitLogs(who, query);
    }

    if (method == 'GET' &&
        path != '/trail/filter' &&
        RegExp(r'^/trail/[^/]+$').hasMatch(path)) {
      return _trailDetail(who, path.substring('/trail/'.length));
    }

    if (method == 'GET' && (path == '/trail' || path == '/list')) {
      return _json({'items': [], 'totalItems': 0});
    }

    if (method == 'GET' && path == '/follow') return _json({'items': []});

    if (method == 'GET' && path == '/trail/filter') {
      return _json({
        'min_distance': 0.0,
        'max_distance': 42000.0,
        'min_elevation_gain': 0.0,
        'max_elevation_gain': 3000.0,
        'min_elevation_loss': 0.0,
        'max_elevation_loss': 2500.0,
        'min_duration': 0.0,
        'max_duration': 86400.0,
      });
    }

    if (method == 'POST' && path == '/search/trails') {
      final blocked = blockedBy(who);
      return _json({
        'hits': [
          for (final t in trails)
            if (!blocked.contains(t.author)) t.toSearchHit(),
        ],
      });
    }

    if (method == 'POST' && path == '/search/lists') {
      final blocked = blockedBy(who);
      final visible = [
        for (final l in lists)
          if (!blocked.contains(l.author)) l,
      ];
      final size = listPageSize;
      if (size == null) {
        return _json({
          'hits': [for (final l in visible) l.toSearchHit()],
        });
      }
      final data = options.data;
      final settings = data is Map ? data['options'] : null;
      final page = settings is Map ? (settings['page'] as int? ?? 1) : 1;
      return _json({
        'hits': [
          for (final l in visible.skip((page - 1) * size).take(size))
            l.toSearchHit(),
        ],
        'totalPages': visible.isEmpty ? 1 : (visible.length / size).ceil(),
      });
    }

    if (method == 'GET' && path == '/search/actor') {
      final blocked = blockedBy(who);
      return _json({
        'hits': [
          for (final id in searchableActorIds)
            if (!blocked.contains(id) && actors[id] != null)
              {
                'id': id,
                'username': actors[id]!.username,
                'preferred_username': actors[id]!.preferredUsername,
                'is_local': actors[id]!.domain == null,
                'domain': actors[id]!.domain ?? '',
                'iri': actors[id]!.toJson()['iri'],
              },
        ],
      });
    }

    if (method == 'GET' && path == '/geocoding/search') {
      return _json({'features': []});
    }

    if (method == 'POST' && path == '/search/trails/cluster') {
      final blocked = blockedBy(who);
      return _json({
        'type': 'FeatureCollection',
        'features': [
          for (final t in trails)
            if (!blocked.contains(t.author))
              {
                'type': 'Feature',
                'geometry': {
                  'type': 'Point',
                  'coordinates': [11.0, 47.0],
                },
                'properties': {'id': t.id, 'point_count': 1},
              },
        ],
      });
    }

    return _json({'message': 'unexpected request $method $path'}, 500);
  }

  /// The `viewer_block` of a record by [authorId] as [who] sees it: the id and
  /// creation time of the block, and null when [who] has not blocked the
  /// author.
  Map<String, dynamic>? _viewerBlock(String who, String authorId) {
    final block = (_blocks[who] ?? const <_Block>[])
        .where((b) => b.blocked == authorId)
        .firstOrNull;
    return block == null ? null : {'id': block.id, 'created': block.created};
  }

  /// A trail with its author. The server answers for a blocked author's trail
  /// like for any other and adds the viewer's block to it.
  ResponseBody _trailDetail(String who, String id) {
    final trail = trails.where((t) => t.id == id).firstOrNull;
    if (trail == null) return _json({}, 404);
    if (actors[trail.author]?.suspended == true) return _suspendedContent();
    return _json({
      ...trail.toRecord(),
      'viewer_block': ?_viewerBlock(who, trail.author),
      'expand': {'author': ?actors[trail.author]?.toJson()},
    });
  }

  /// What the server answers for a trail or list of a suspended author.
  ResponseBody _suspendedContent() => _json({
    'status': 403,
    'message': 'This content is not available.',
    'data': {
      'content': {
        'code': 'suspended',
        'message': 'This content is not available.',
      },
    },
  }, 403);

  Map<String, dynamic> _page(List<Map<String, dynamic>> items) => {
    'items': items,
    'page': 1,
    'perPage': 30,
    'totalItems': items.length,
    'totalPages': 1,
  };

  /// The comments of a trail. Those of blocked authors stay out unless
  /// `show_blocked` names the author.
  ResponseBody _comments(String who, String trailId, Map<String, dynamic> q) {
    final blocked = blockedBy(who);
    return _json(
      _page([
        for (final c in comments)
          if (c.trailId == trailId &&
              (!blocked.contains(c.author) || q['show_blocked'] == c.author))
            {
              ...c.toRecord(actors[c.author]),
              'viewer_block': ?_viewerBlock(who, c.author),
            },
      ]),
    );
  }

  /// The summit logs of a trail. Those of blocked authors stay out, whatever
  /// `show_blocked` says.
  ResponseBody _summitLogs(String who, Map<String, dynamic> q) {
    final blocked = blockedBy(who);
    final trailId = RegExp(r"trail='([^']+)'")
        .firstMatch('${q['filter']}')
        ?.group(1);
    return _json(
      _page([
        for (final l in summitLogs)
          if (l.trailId == trailId && !blocked.contains(l.author))
            {
              ...l.toRecord(actors[l.author]),
              'viewer_block': ?_viewerBlock(who, l.author),
            },
      ]),
    );
  }

  /// A list with its author and trails. The server still answers for a list
  /// of a blocked author and adds the viewer's block to it, but leaves the
  /// trails of blocked authors out of the expanded trails unless
  /// `show_blocked` names the author. The raw trail ids stay.
  ResponseBody _listDetail(String who, String id, Map<String, dynamic> query) {
    final list = lists.where((l) => l.id == id).firstOrNull;
    if (list == null) return _json({}, 404);
    if (actors[list.author]?.suspended == true) return _suspendedContent();
    final blocked = blockedBy(who);
    return _json({
      'id': list.id,
      'name': list.id,
      'author': list.author,
      'public': true,
      'trails': list.trailIds,
      'created': '2024-01-01 00:00:00.000Z',
      'updated': '2024-01-01 00:00:00.000Z',
      'viewer_block': ?_viewerBlock(who, list.author),
      'expand': {
        'author': ?actors[list.author]?.toJson(),
        'trails': [
          for (final t in trails)
            if (list.trailIds.contains(t.id) &&
                (!blocked.contains(t.author) ||
                    query['show_blocked'] == t.author))
              {...t.toRecord(), 'viewer_block': ?_viewerBlock(who, t.author)},
        ],
      },
    });
  }

  /// Whether [who] sees nothing of [actor]'s profile content: the actor is
  /// blocked and the request does not carry the actor id in `show_blocked`.
  bool _hidden(String who, TestActor actor, Map<String, dynamic> query) =>
      blockedBy(who).contains(actor.id) && query['show_blocked'] != actor.id;

  ResponseBody _profileFeed(
    String who,
    TestActor actor,
    Map<String, dynamic> query,
  ) {
    final rows = _hidden(who, actor, query)
        ? const <TestList>[]
        : [
            for (final l in lists)
              if (l.author == actor.id) l,
          ];
    final page = int.tryParse('${query['page']}') ?? 1;
    final size = profilePageSize ?? (rows.isEmpty ? 10 : rows.length);
    return _json({
      'items': [
        for (final l in rows.skip((page - 1) * size).take(size))
          {
            'id': 'feed-${l.id}',
            'actor': actor.id,
            'type': 'list',
            'created': '2024-01-01 00:00:00.000Z',
            'expand': {
              'item': {'id': l.id, 'name': l.id, 'author': l.author},
            },
          },
      ],
      'page': page,
      'perPage': size,
      'totalPages': rows.isEmpty ? 1 : (rows.length / size).ceil(),
      'totalItems': rows.length,
    });
  }

  /// The trails or lists of a profile. A blocked profile answers empty unless
  /// `show_blocked` names it, and the rows then carry the viewer's block.
  ResponseBody _profileHits(
    String who,
    TestActor actor,
    String kind,
    Map<String, dynamic> query,
    Object? data,
  ) {
    final hidden = _hidden(who, actor, query);
    final stamp = _viewerBlock(who, actor.id);
    final rows = <Map<String, dynamic>>[
      if (!hidden && kind == 'lists')
        for (final l in lists)
          if (l.author == actor.id)
            {...l.toSearchHit(), 'viewer_block': ?stamp},
      if (!hidden && kind == 'trails')
        for (final t in trails)
          if (t.author == actor.id)
            {...t.toSearchHit(), 'viewer_block': ?stamp},
    ];
    final settings = data is Map ? data['options'] : null;
    final page = settings is Map ? (settings['page'] as int? ?? 1) : 1;
    final size = profilePageSize ?? (rows.isEmpty ? 10 : rows.length);
    return _json({
      'hits': rows.skip((page - 1) * size).take(size).toList(),
      'totalPages': rows.isEmpty ? 1 : (rows.length / size).ceil(),
    });
  }

  ResponseBody _listFollows(
    String who,
    String handle,
    Map<String, dynamic> query,
  ) {
    final type = query['type'] as String? ?? 'followers';
    final page = int.tryParse('${query['page']}') ?? 1;
    final blocked = blockedBy(who);
    final visible = [
      for (final id in _follows['$handle|$type'] ?? const <String>[])
        if (!blocked.contains(id) && actors[id] != null) actors[id]!,
    ];
    final size = followsPageSize;
    return _json({
      'items': [
        for (final a in visible.skip((page - 1) * size).take(size)) a.toJson(),
      ],
      'page': page,
      'perPage': size,
      'totalItems': visible.length,
      'totalPages': visible.isEmpty ? 1 : (visible.length / size).ceil(),
    });
  }

  ResponseBody _listBlocks(String who, Map<String, dynamic> query) {
    var rows = [...(_blocks[who] ?? const <_Block>[])];
    rows.sort((a, b) {
      final byCreated = b.created.compareTo(a.created);
      return byCreated != 0 ? byCreated : b.id.compareTo(a.id);
    });

    final filter = query['filter'] as String?;
    if (filter != null) {
      final match = _cursor.firstMatch(filter);
      if (match == null) return _json({'message': 'bad filter'}, 400);
      final created = match.group(1)!;
      final id = match.group(2)!;
      rows = [
        for (final b in rows)
          if (b.created.compareTo(created) < 0 ||
              (b.created == created && b.id.compareTo(id) < 0))
            b,
      ];
    }

    final perPage = (int.tryParse('${query['perPage']}') ?? 30).clamp(1, 1000);
    final page = rows.take(perPage).toList();
    return _json({
      'items': [
        for (final b in page)
          {
            'id': b.id,
            'blocked': b.blocked,
            'blocker': who,
            'created': b.created,
            'expand': {'blocked': ?actors[b.blocked]?.toJson()},
          },
      ],
      'page': 1,
      'perPage': perPage,
      'totalItems': rows.length,
      'totalPages': 1,
    });
  }

  /// Accepts a report once per account, record and category, as the server
  /// does.
  ResponseBody _report(String who, RequestOptions options) {
    final data = options.data;
    if (data is! FormData) return _json({}, 400);
    String? field(String name) =>
        data.fields.where((f) => f.key == name).firstOrNull?.value;
    final key =
        '$who|${field('target_kind')}|${field('target_id')}|'
        '${field('category')}';
    if (!_reported.add(key)) {
      return _json({
        'status': 400,
        'message': 'Failed to create record.',
        'data': {
          'report': {'code': 'report_duplicate', 'message': 'duplicate'},
        },
      }, 400);
    }
    return _json({
      'id': 'report${_reported.length.toString().padLeft(9, '0')}',
    });
  }

  ResponseBody _json(Object body, [int status = 200]) =>
      ResponseBody.fromString(
        jsonEncode(body),
        status,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );

  @override
  void close({bool force = false}) {}
}

/// A [BlockedUsers] that starts from a fixed state and sends nothing, for
/// tests that only need the set to hold a given answer.
class StubBlockedUsers extends BlockedUsers {
  StubBlockedUsers(this._initial);

  final BlockedUsersState _initial;

  @override
  BlockedUsersState build() => _initial;

  @override
  Future<void> refresh() async {}
}

/// A [BlockedUsers] whose set the test changes by hand. It sends nothing.
class SettableBlockedUsers extends BlockedUsers {
  SettableBlockedUsers([this._initial = const {}]);

  final Set<String> _initial;

  @override
  BlockedUsersState build() => _state(_initial, 'user-me', false);

  @override
  Future<void> refresh() async {}

  void set(
    Set<String> actorIds, {
    String accountId = 'user-me',
    bool isLoading = false,
  }) {
    state = _state(actorIds, accountId, isLoading);
  }

  static BlockedUsersState _state(
    Set<String> actorIds,
    String accountId,
    bool isLoading,
  ) => BlockedUsersState(
    accountId: accountId,
    isLoading: isLoading,
    byActorId: {
      for (final id in actorIds)
        id: BlockedUser(blockId: 'block-$id', actorId: id),
    },
  );
}
