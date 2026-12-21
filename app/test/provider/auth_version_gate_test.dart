import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:objectbox/objectbox.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:wanderer/entities/active_navigation_entity.dart';
import 'package:wanderer/entities/settings_entity.dart';
import 'package:wanderer/entities/trail_entity.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/models/server_instance.dart';
import 'package:wanderer/models/user.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/cookie_jar_provider.dart';
import 'package:wanderer/provider/objectbox_store_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/provider/welcome/recent_servers_provider.dart';
import 'package:wanderer/provider/welcome/rejected_server_provider.dart';
import 'package:wanderer/provider/welcome/server_selection_provider.dart';

// ---------------------------------------------------------------------------
// Drives the real Auth start-up check against a fake server. Plain
// `flutter test` has no ObjectBox native library, so the store is a fake that
// remembers which boxes were written to.
// ---------------------------------------------------------------------------

const _serverUrl = 'https://server.example';

Map<String, dynamic> _userJson(String id) => {
  'id': id,
  'collectionId': 'users',
  'collectionName': 'users',
  'created': '2026-01-01T00:00:00.000Z',
  'updated': '2026-01-01T00:00:00.000Z',
  'username': 'hiker',
  'email': 'hiker@example.com',
  'emailVisibility': false,
  'verified': true,
  'expand': {
    'activitypub_actors_via_user': {
      'id': 'actor-$id',
      'collectionId': 'actors',
      'collectionName': 'activitypub_actors',
      'created': '2026-01-01T00:00:00.000Z',
      'updated': '2026-01-01T00:00:00.000Z',
      'username': 'hiker',
      'preferred_username': 'hiker',
      'iri': 'https://server.example/api/v1/activitypub/user/hiker',
      'inbox': 'https://server.example/api/v1/activitypub/user/hiker/inbox',
      'public_key': 'key',
      'last_fetched': '2026-01-01T00:00:00.000Z',
      'user': id,
    },
  },
};

UserEntity _savedUser() =>
    User.fromJson(_userJson('user1')).toEntity(serverUrl: _serverUrl);

class _MemoryCookieStorage implements Storage {
  final _data = <String, String>{};

  @override
  Future<void> init(bool persistSession, bool ignoreExpires) async {}

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> write(String key, String value) async => _data[key] = value;

  @override
  Future<void> delete(String key) async => _data.remove(key);

  @override
  Future<void> deleteAll(List<String> keys) async => keys.forEach(_data.remove);
}

class _FakeBox<T> extends Fake implements Box<T> {
  _FakeBox(this._store);

  final _FakeStore _store;
  final rows = <T>[];

  @override
  List<T> getAll() => List.of(rows);

  @override
  int put(T object, {PutMode mode = PutMode.put}) {
    _store.changed.add(T);
    rows.add(object);
    return rows.length;
  }

  @override
  int removeAll() {
    _store.changed.add(T);
    final count = rows.length;
    rows.clear();
    return count;
  }

  @override
  QueryBuilder<T> query([Condition<T>? qc]) => _FirstRowBuilder<T>(rows);
}

class _FirstRowBuilder<T> extends Fake implements QueryBuilder<T> {
  _FirstRowBuilder(this._rows);

  final List<T> _rows;

  @override
  Query<T> build() => _FirstRowQuery<T>(_rows);
}

class _FirstRowQuery<T> extends Fake implements Query<T> {
  _FirstRowQuery(this._rows);

  final List<T> _rows;

  @override
  T? findFirst() => _rows.firstOrNull;

  @override
  void close() {}
}

class _FakeStore extends Fake implements Store {
  final _boxes = <Type, Object>{};

  /// The entity types of every box that was written to.
  final changed = <Type>{};

  bool transactionRan = false;

  _FakeBox<T> typed<T>() =>
      _boxes.putIfAbsent(T, () => _FakeBox<T>(this)) as _FakeBox<T>;

  @override
  Box<T> box<T>() => typed<T>();

  @override
  R runInTransaction<R>(TxMode mode, R Function() fn) {
    transactionRan = true;
    return fn();
  }
}

class _TestObjectBox extends ObjectBox {
  _TestObjectBox(this._store);

  final Store _store;

  @override
  Store build() => _store;
}

class _NoServerSelected extends ServerSelectionNotifier {
  @override
  Future<ServerState> build() async => ServerState(const [], null);
}

class _RecentServers extends RecentServersNotifier {
  @override
  List<ServerInstance> build() => const [
    ServerInstance(name: 'Home', url: _serverUrl),
  ];
}

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.path);

  final String path;

  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

typedef _Answer = FutureOr<ResponseBody> Function(RequestOptions options);

ResponseBody _json(Object body, int status) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

ResponseBody _page(int status) => ResponseBody.fromString(
  '<!doctype html><title>Login</title>',
  status,
  headers: {
    Headers.contentTypeHeader: ['text/html'],
  },
);

_Answer _nodeInfo(String? version, {String name = 'wanderer'}) =>
    (_) => _json({
      'version': '2.1',
      'software': {'name': name, 'version': version},
    }, 200);

_Answer _status(int status) =>
    (_) => _json({'message': 'unavailable'}, status);

_Answer _htmlPage(int status) =>
    (_) => _page(status);

_Answer _connectionError() =>
    (options) => throw DioException.connectionError(
      requestOptions: options,
      reason: 'offline',
    );

_Answer _receiveTimeout() =>
    (options) => throw DioException.receiveTimeout(
      timeout: const Duration(seconds: 1),
      requestOptions: options,
    );

_Answer _user(String id) =>
    (_) => _json(_userJson(id), 200);

_Answer _suspended() =>
    (_) => _json({
      'message': 'This account is suspended.',
      'data': {
        'account': {'code': 'account_suspended'},
      },
    }, 403);

class _Server implements HttpClientAdapter {
  _Answer nodeInfo = _nodeInfo('0.22.0');
  _Answer user = _user('user1');

  final requests = <RequestOptions>[];

  List<RequestOptions> to(String suffix) =>
      requests.where((r) => r.path.endsWith(suffix)).toList();

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (options.path.endsWith('/.well-known/nodeinfo/2.1')) {
      return nodeInfo(options);
    }
    if (options.path.endsWith('/auth/login')) {
      return _json({'token': 'token', 'record': _userJson('user2')}, 200);
    }
    if (options.path.endsWith('/user/user1')) return user(options);
    if (options.path.endsWith('/user/user2')) return _user('user2')(options);
    return _json({'message': 'unexpected request'}, 500);
  }

  @override
  void close({bool force = false}) {}
}

class _Harness {
  _Harness._(this.server, this.store, this.container, this.documents);

  final _Server server;
  final _FakeStore store;
  final ProviderContainer container;
  final Directory documents;

  UserEntity? get user => container.read(authProvider).value;

  RejectedServerState? get rejected => container.read(rejectedServerProvider);

  List<ToastMessage> get toasts => container.read(toastProvider);

  /// Starts the app with the saved session and lets the check run.
  Future<void> start() async {
    await container.read(authProvider.future);
    await settle();
  }

  /// Lets requests, sign-outs and the rebuild after a sign-out finish.
  Future<void> settle() async {
    await pumpEventQueue(times: 400);
    await container.read(authProvider.future);
    await pumpEventQueue(times: 400);
  }

  List<Type> get written => store.changed.toList();
}

Future<_Harness> _harness({
  _Answer? nodeInfo,
  _Answer? user,
  List<ActiveNavigationEntity> running = const [],
  List<Override> overrides = const [],
}) async {
  final documents = Directory.systemTemp.createTempSync('auth_version_gate_');
  addTearDown(() => documents.deleteSync(recursive: true));
  for (final kept in ['library', 'regions', 'unsynced', 'map_cache']) {
    Directory(p.join(documents.path, kept)).createSync();
    File(p.join(documents.path, kept, 'keep.bin')).writeAsStringSync('x');
  }
  PathProviderPlatform.instance = _FakePathProvider(documents.path);

  final server = _Server();
  if (nodeInfo != null) server.nodeInfo = nodeInfo;
  if (user != null) server.user = user;

  final store = _FakeStore();
  store.typed<UserEntity>().rows.add(_savedUser());
  store.typed<ActiveNavigationEntity>().rows.addAll(running);

  final jar = PersistCookieJar(storage: _MemoryCookieStorage());
  await jar.saveFromResponse(Uri.parse(_serverUrl), [Cookie('pb_auth', 'x')]);

  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      objectBoxProvider.overrideWith(() => _TestObjectBox(store)),
      cookieJarProvider.overrideWithValue(jar),
      serverSelectionProvider.overrideWith(_NoServerSelected.new),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  container.read(apiProvider).httpClientAdapter = server;
  container.listen(authProvider, (_, _) {});
  store.changed.clear();
  return _Harness._(server, store, container, documents);
}

ActiveNavigationEntity _session(ActiveSessionType type) =>
    ActiveNavigationEntity(
      sessionType: type,
      updatedAtUtc: DateTime.utc(2026, 1, 1),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('a server that is too old', () {
    test(
      'signs the user out and keeps the server for the welcome screen',
      () async {
        final h = await _harness(nodeInfo: _nodeInfo('0.21.2'));

        await h.start();

        expect(h.user, isNull);
        expect(h.rejected?.version, '0.21.2');
        expect(h.rejected?.server.url, _serverUrl);
        expect(h.store.typed<UserEntity>().rows, isEmpty);
        expect(h.store.transactionRan, isTrue);
        expect(h.store.typed<ActiveNavigationEntity>().rows, isEmpty);
        expect(h.server.to('/.well-known/nodeinfo/2.1'), hasLength(1));
      },
    );

    test('names the server the way the recent servers do', () async {
      final h = await _harness(
        nodeInfo: _nodeInfo('0.21.2'),
        overrides: [recentServersProvider.overrideWith(_RecentServers.new)],
      );

      await h.start();

      expect(h.rejected?.server.name, 'Home');
    });

    test('is not signed out with the minimum version or a newer one', () async {
      for (final version in ['0.22.0', '0.22.0-app', '0.22.1', 'dev', null]) {
        final h = await _harness(nodeInfo: _nodeInfo(version));

        await h.start();

        expect(h.user?.id, 'user1', reason: '$version');
        expect(h.rejected, isNull, reason: '$version');
        expect(h.server.to('/user/user1'), hasLength(1), reason: '$version');
      }
    });

    test('removes no trail, download, draft or region', () async {
      final h = await _harness(nodeInfo: _nodeInfo('0.21.2'));

      await h.start();

      expect(h.user, isNull);
      expect(
        h.written.toSet(),
        isNot(contains(TrailEntity)),
        reason: 'no trail row is written',
      );
      expect(
        h.written.toSet().difference({
          UserEntity,
          SettingsEntity,
          ActiveNavigationEntity,
        }),
        isEmpty,
      );
      for (final kept in ['library', 'regions', 'unsynced', 'map_cache']) {
        expect(
          File(p.join(h.documents.path, kept, 'keep.bin')).existsSync(),
          isTrue,
          reason: kept,
        );
      }
    });
  });

  group('an answer that does not decide', () {
    final undecided = <String, _Answer>{
      'a 500': _status(500),
      'a 503': _status(503),
      'a connection error': _connectionError(),
      'a receive timeout': _receiveTimeout(),
    };

    for (final entry in undecided.entries) {
      test('${entry.key} keeps the user signed in', () async {
        final h = await _harness(nodeInfo: entry.value);

        await h.start();

        expect(h.user?.id, 'user1');
        expect(h.rejected, isNull);
        expect(h.server.to('/user/user1'), hasLength(1));
        expect(h.store.transactionRan, isFalse);
      });
    }
  });

  group('a server without a wanderer NodeInfo', () {
    final missing = <String, _Answer>{
      'a 404': _status(404),
      'a web page with 200': _htmlPage(200),
      'another software': _nodeInfo('4.2.0', name: 'mastodon'),
    };

    for (final entry in missing.entries) {
      test('signs out when its API answers for the user ('
          '${entry.key})', () async {
        final h = await _harness(nodeInfo: entry.value);

        await h.start();

        expect(h.server.to('/user/user1'), hasLength(1));
        expect(h.user, isNull);
        expect(h.rejected?.server.url, _serverUrl);
        expect(h.rejected?.version, isNull);
      });
    }

    final failing = <String, _Answer>{
      'a connection error': _connectionError(),
      'a 502': _status(502),
      'a page that is no user': _htmlPage(200),
    };

    for (final entry in failing.entries) {
      test('keeps the user when its API does not answer for the user '
          '(${entry.key})', () async {
        final h = await _harness(nodeInfo: _status(404), user: entry.value);

        await h.start();

        expect(h.server.to('/user/user1'), hasLength(1));
        expect(h.user?.id, 'user1');
        expect(h.rejected, isNull);
        expect(h.store.transactionRan, isFalse);
      });
    }
  });

  group('a navigation or recording that is stored as running', () {
    for (final type in ActiveSessionType.values) {
      test('is never interrupted (${type.name})', () async {
        final session = _session(type);
        final h = await _harness(
          nodeInfo: _nodeInfo('0.21.2'),
          running: [session],
        );

        await h.start();

        expect(h.server.to('/.well-known/nodeinfo/2.1'), isEmpty);
        expect(h.user?.id, 'user1');
        expect(h.rejected, isNull);
        expect(h.store.typed<ActiveNavigationEntity>().rows, [session]);
      });
    }

    test('is not interrupted by a start while the check is running', () async {
      final hold = Completer<void>();
      final h = await _harness(
        nodeInfo: (options) async {
          await hold.future;
          return _nodeInfo('0.21.2')(options);
        },
      );
      final started = h.container.read(authProvider.future);
      await started;
      await h.settle();
      expect(h.server.to('/.well-known/nodeinfo/2.1'), hasLength(1));

      final session = _session(ActiveSessionType.rec);
      h.store.typed<ActiveNavigationEntity>().rows.add(session);
      hold.complete();
      await h.settle();

      expect(h.user?.id, 'user1');
      expect(h.rejected, isNull);
      expect(h.store.typed<ActiveNavigationEntity>().rows, [session]);
    });

    test('is not interrupted when the API answers without NodeInfo', () async {
      final hold = Completer<void>();
      final h = await _harness(
        nodeInfo: _status(404),
        user: (options) async {
          await hold.future;
          return _user('user1')(options);
        },
      );
      await h.container.read(authProvider.future);
      await h.settle();
      expect(h.server.to('/user/user1'), hasLength(1));

      final session = _session(ActiveSessionType.nav);
      h.store.typed<ActiveNavigationEntity>().rows.add(session);
      hold.complete();
      await h.settle();

      expect(h.user?.id, 'user1');
      expect(h.rejected, isNull);
      expect(h.store.typed<ActiveNavigationEntity>().rows, [session]);
    });
  });

  group('an answer that arrives late', () {
    test('signs nobody out after the user signed out', () async {
      final hold = Completer<void>();
      final h = await _harness(
        nodeInfo: (options) async {
          await hold.future;
          return _nodeInfo('0.21.2')(options);
        },
      );
      await h.container.read(authProvider.future);
      await h.settle();

      await h.container.read(authProvider.notifier).logout();
      hold.complete();
      await h.settle();

      expect(h.user, isNull);
      expect(h.rejected, isNull);
    });

    test('signs nobody out after another account signed in', () async {
      final hold = Completer<void>();
      final h = await _harness(
        nodeInfo: (options) async {
          await hold.future;
          return _nodeInfo('0.21.2')(options);
        },
      );
      await h.container.read(authProvider.future);
      await h.settle();

      await h.container.read(authProvider.notifier).login('hiker', 'secret');
      expect(h.user?.id, 'user2');
      hold.complete();
      await h.settle();

      expect(h.user?.id, 'user2');
      expect(h.rejected, isNull);
      expect(
        h.store.typed<UserEntity>().rows.map((u) => u.id),
        contains('user2'),
      );
    });

    test('signs nobody out when the session was restored again', () async {
      final hold = Completer<void>();
      var calls = 0;
      final h = await _harness(
        nodeInfo: (options) async {
          if (++calls > 1) return _nodeInfo('0.22.0')(options);
          await hold.future;
          return _nodeInfo('0.21.2')(options);
        },
      );
      await h.container.read(authProvider.future);
      await h.settle();

      h.container.invalidate(authProvider);
      await h.container.read(authProvider.future);
      await h.settle();
      hold.complete();
      await h.settle();

      expect(calls, 2);
      expect(h.user?.id, 'user1');
      expect(h.rejected, isNull);
    });
  });

  group('a suspended account', () {
    test('is signed out with the message the sign-in shows', () async {
      final h = await _harness(user: _suspended());

      await h.start();

      expect(h.user, isNull);
      expect(h.rejected, isNull);
      expect(h.toasts.map((t) => t.text), ['This account is suspended.']);
      expect(h.toasts.single.type, ToastType.error);
    });

    test('is not told anything for another rejection', () async {
      for (final status in [401, 403]) {
        final h = await _harness(
          user: (_) => _json({'message': 'No.', 'data': {}}, status),
        );

        await h.start();

        expect(h.user, isNull, reason: '$status');
        expect(h.toasts, isEmpty, reason: '$status');
      }
    });
  });
}
