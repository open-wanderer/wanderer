import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/welcome/rejected_server_provider.dart';
import 'package:wanderer/provider/welcome/server_selection_provider.dart';
import 'package:wanderer/util/server_compatibility.dart';

part 'server_compatibility_provider.g.dart';

/// Whether the server at [serverUrl] is compatible with the app.
///
/// Keyed by URL so it runs as soon as a server is selected, before anyone
/// types credentials, and again for every server switched to. Takes the URL
/// explicitly rather than reading [apiProvider]'s base URL, so it never races
/// the base-URL update that accompanies a selection.
@riverpod
Future<ServerCompatibility> serverCompatibility(Ref ref, String serverUrl) {
  return checkServerCompatibility(ref.read(apiProvider), serverUrl);
}

/// Whether a server is blocked given what its NodeInfo check [answer]ed, once
/// it has: [wasRejected] is whether the user was signed out from it for being
/// too old.
///
/// A definite answer decides. Without one (the check is running, or could not
/// tell) only a server the user was signed out from stays blocked: any other
/// server is not blocked on anything less than a definite answer, which would
/// lock people out of a working server over a moment offline.
bool isServerBlocked(ServerCompatibility? answer, {required bool wasRejected}) {
  if (answer?.isCompatible != null) return answer!.isIncompatible;
  return wasRejected;
}

/// Whether the currently selected server is blocked, see [isServerBlocked] -
/// what the welcome, login and register screens block on.
@riverpod
bool selectedServerIncompatible(Ref ref) {
  final url = ref.watch(serverSelectionProvider).value?.selectedServer?.url;
  if (url == null) return false;
  final wasRejected = ref.watch(rejectedServerProvider)?.isFor(url) ?? false;
  return isServerBlocked(
    ref.watch(serverCompatibilityProvider(url)).value,
    wasRejected: wasRejected,
  );
}

/// Whether the signed-in user's server can fetch terrain heights, from its
/// NodeInfo. False while that is unknown or nobody is signed in, so the
/// elevation items stay hidden. A restored session has no selected server,
/// so this reads the server the session belongs to.
@riverpod
bool terrainElevationAvailable(Ref ref) {
  final url = ref.watch(authProvider).value?.serverUrl;
  if (url == null) return false;
  return ref.watch(serverCompatibilityProvider(url)).value?.terrainElevation ??
      false;
}
