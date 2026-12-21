import 'dart:async';

import 'package:dio/dio.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/models/server_instance.dart';
import 'package:wanderer/provider/welcome/rejected_server_provider.dart';

part 'server_selection_provider.g.dart';

class ServerState {
  List<ServerInstance> availableServers;
  ServerInstance? selectedServer;

  ServerState(this.availableServers, this.selectedServer);
}

@riverpod
class ServerSelectionNotifier extends _$ServerSelectionNotifier {
  /// Raised by every [build], so an answer for the list requested by an
  /// earlier build is told apart from the current one: the notifier instance
  /// survives a rebuild.
  int _generation = 0;

  /// The public list of servers.
  Future<List<ServerInstance>> fetchServers() async {
    final dio = Dio();
    final response = await dio.get('https://wanderer.to/server/servers.json');

    final List<dynamic> data = response.data;
    return data.map((json) => ServerInstance.fromJson(json)).toList();
  }

  /// Starts with the server of a forced sign-out selected and loads the list
  /// behind it, so the welcome screen can explain the sign-out from its first
  /// frame, also when the list cannot be loaded. Without such a server the
  /// state waits for the list.
  ///
  /// A server chosen while the list loads stays selected when it arrives.
  /// The rejected server is read, not watched: clearing it must not rebuild
  /// the selection.
  @override
  FutureOr<ServerState> build() {
    final generation = ++_generation;
    final rejected = ref.read(rejectedServerProvider);
    if (rejected == null) return _loadAndKeepSelection();

    unawaited(_fillList(generation));
    return ServerState(const [], rejected.server);
  }

  Future<ServerState> _loadAndKeepSelection() async {
    final servers = await fetchServers();
    return ServerState(servers, state.value?.selectedServer);
  }

  Future<void> _fillList(int generation) async {
    final List<ServerInstance> servers;
    try {
      servers = await fetchServers();
    } catch (_) {
      return;
    }
    if (!ref.mounted || generation != _generation) return;
    state = AsyncData(ServerState(servers, state.value?.selectedServer));
  }

  void setSelectedServer(ServerInstance server) {
    final rejected = ref.read(rejectedServerProvider);
    if (rejected != null && !rejected.isFor(server.url)) {
      ref.read(rejectedServerProvider.notifier).clear();
    }

    // A "Last used" entry can be tapped while the
    // servers.json fetch is still loading or has failed (e.g. wanderer.to is
    // down but a self-hosted instance is up), so `requireValue` would throw
    // here. The list is empty in that window and fills in when it arrives,
    // keeping this selection.
    final newState = ServerState(
      state.value?.availableServers ?? const [],
      server,
    );
    state = AsyncValue.data(newState);
  }
}
