import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/server_instance.dart';
import 'package:wanderer/provider/welcome/rejected_server_provider.dart';
import 'package:wanderer/provider/welcome/server_selection_provider.dart';

// ---------------------------------------------------------------------------
// setSelectedServer must succeed regardless of whether the servers.json fetch
// that backs `build()` succeeded, failed, or is still in flight — a "Last
// used" entry (quick-260926-ijp) can be tapped in any of those states.
// ---------------------------------------------------------------------------

class _ThrowingServerSelection extends ServerSelectionNotifier {
  @override
  Future<ServerState> build() async {
    throw Exception('servers.json fetch failed');
  }
}

class _SucceedingServerSelection extends ServerSelectionNotifier {
  @override
  Future<ServerState> build() async {
    return ServerState(const [
      ServerInstance(name: 'W', url: 'https://wanderer.to'),
    ], null);
  }
}

class _ListedServerSelection extends ServerSelectionNotifier {
  _ListedServerSelection(this._list);

  final Future<List<ServerInstance>> Function() _list;

  @override
  Future<List<ServerInstance>> fetchServers() => _list();
}

const _listed = ServerInstance(name: 'W', url: 'https://wanderer.to');
const _old = ServerInstance(name: 'Old', url: 'https://old.example');

ProviderContainer _listedContainer(
  Future<List<ServerInstance>> Function() list, {
  ServerInstance? rejected,
  String? version,
}) {
  final container = ProviderContainer(
    retry: (retryCount, error) => null,
    overrides: [
      serverSelectionProvider.overrideWith(() => _ListedServerSelection(list)),
    ],
  );
  addTearDown(container.dispose);
  if (rejected != null) {
    container
        .read(rejectedServerProvider.notifier)
        .set(rejected, version: version);
  }
  container.listen(serverSelectionProvider, (_, _) {});
  return container;
}

void main() {
  test(
    'setSelectedServer succeeds when the servers.json fetch failed',
    () async {
      final container = ProviderContainer(
        // Riverpod's default AsyncNotifier retry (up to 10 exponential-backoff
        // attempts) would otherwise keep this build in a retrying loading
        // state well past the test's own timeout. This test only cares about
        // setSelectedServer's behavior once the fetch has settled to an
        // error, so retries are disabled here.
        retry: (retryCount, error) => null,
        overrides: [
          serverSelectionProvider.overrideWith(_ThrowingServerSelection.new),
        ],
      );
      addTearDown(container.dispose);
      container.listen(serverSelectionProvider, (_, _) {});

      // Let build() run and settle into an error state before selecting.
      await expectLater(
        container.read(serverSelectionProvider.future),
        throwsException,
      );

      const selected = ServerInstance(url: 'https://self.hosted.example');
      container
          .read(serverSelectionProvider.notifier)
          .setSelectedServer(selected);

      final state = container.read(serverSelectionProvider);
      expect(state.hasError, isFalse);
      expect(state.value?.availableServers, isEmpty);
      expect(state.value?.selectedServer, selected);
    },
  );

  test(
    'setSelectedServer keeps the fetched availableServers on success',
    () async {
      final container = ProviderContainer(
        overrides: [
          serverSelectionProvider.overrideWith(_SucceedingServerSelection.new),
        ],
      );
      addTearDown(container.dispose);
      container.listen(serverSelectionProvider, (_, _) {});

      await container.read(serverSelectionProvider.future);

      const selected = ServerInstance(url: 'https://self.hosted.example');
      container
          .read(serverSelectionProvider.notifier)
          .setSelectedServer(selected);

      final state = container.read(serverSelectionProvider);
      expect(state.hasError, isFalse);
      expect(state.value?.availableServers, hasLength(1));
      expect(state.value?.availableServers.single.name, 'W');
      expect(state.value?.selectedServer, selected);
    },
  );
  group('after a sign-out from a server that is too old', () {
    test('selects that server before the list arrives and keeps it', () async {
      final list = Completer<List<ServerInstance>>();
      final container = _listedContainer(
        () => list.future,
        rejected: _old,
        version: '0.21.2',
      );

      final first = container.read(serverSelectionProvider);
      expect(first.hasValue, isTrue);
      expect(first.value?.selectedServer, _old);
      expect(first.value?.availableServers, isEmpty);

      list.complete([_listed]);
      await pumpEventQueue();

      final state = container.read(serverSelectionProvider).value;
      expect(state?.availableServers, [_listed]);
      expect(state?.selectedServer, _old);
    });

    test('stays usable when the list cannot be loaded', () async {
      final container = _listedContainer(
        () async => throw Exception('offline'),
        rejected: _old,
      );

      await pumpEventQueue();

      final state = container.read(serverSelectionProvider);
      expect(state.hasError, isFalse);
      expect(state.value?.availableServers, isEmpty);
      expect(state.value?.selectedServer, _old);
    });

    test('keeps a server chosen while the list loads', () async {
      final list = Completer<List<ServerInstance>>();
      final container = _listedContainer(() => list.future, rejected: _old);

      container
          .read(serverSelectionProvider.notifier)
          .setSelectedServer(_listed);
      list.complete([_listed]);
      await pumpEventQueue();

      final state = container.read(serverSelectionProvider).value;
      expect(state?.selectedServer, _listed);
      expect(state?.availableServers, [_listed]);
    });

    test('forgets the rejected server when another one is chosen', () {
      final container = _listedContainer(() async => [_listed], rejected: _old);

      container
          .read(serverSelectionProvider.notifier)
          .setSelectedServer(_listed);

      expect(container.read(rejectedServerProvider), isNull);
    });

    test('keeps the rejected server when the same one is chosen again', () {
      final container = _listedContainer(
        () async => [_listed],
        rejected: _old,
        version: '0.21.2',
      );

      container
          .read(serverSelectionProvider.notifier)
          .setSelectedServer(const ServerInstance(url: 'https://OLD.example/'));

      expect(container.read(rejectedServerProvider)?.version, '0.21.2');
    });
  });

  group('without a rejected server', () {
    test('a list that cannot be loaded is an error', () async {
      final container = _listedContainer(
        () async => throw Exception('offline'),
      );

      await expectLater(
        container.read(serverSelectionProvider.future),
        throwsException,
      );
      expect(container.read(serverSelectionProvider).hasError, isTrue);
    });

    test('a server chosen while the list loads is still selected', () async {
      final list = Completer<List<ServerInstance>>();
      final container = _listedContainer(() => list.future);
      container.read(serverSelectionProvider);

      container.read(serverSelectionProvider.notifier).setSelectedServer(_old);
      list.complete([_listed]);
      await pumpEventQueue();

      final state = container.read(serverSelectionProvider).value;
      expect(state?.selectedServer, _old);
      expect(state?.availableServers, [_listed]);
    });
  });
}
