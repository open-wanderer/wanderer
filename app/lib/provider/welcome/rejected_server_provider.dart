import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/models/server_instance.dart';
import 'package:wanderer/util/server_url.dart';

part 'rejected_server_provider.g.dart';

/// The server a user was signed out from because it is too old for the app,
/// and the version it reported when it did.
class RejectedServerState {
  const RejectedServerState(this.server, [this.version]);

  final ServerInstance server;

  /// The version the server reported, when it reported one.
  final String? version;

  /// Whether [url] addresses the same server, ignoring case and a trailing
  /// slash.
  bool isFor(String url) {
    final mine = normalizeServerUrl(server.url)?.toLowerCase();
    final theirs = normalizeServerUrl(url)?.toLowerCase();
    return mine != null && mine == theirs;
  }
}

/// Carries the server of a forced sign-out to the welcome screen, which
/// shows why the user is there.
///
/// Held in memory only: after the next app start nobody is signed in and the
/// welcome screen works as usual. It is set by the sign-out itself and is not
/// account data, so it stays out of the account-scoped providers.
@Riverpod(keepAlive: true)
class RejectedServer extends _$RejectedServer {
  @override
  RejectedServerState? build() => null;

  void set(ServerInstance server, {String? version}) {
    state = RejectedServerState(server, version);
  }

  void clear() {
    if (state != null) state = null;
  }
}
