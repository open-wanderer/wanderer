import 'package:dio/dio.dart';

/// The oldest wanderer server version the app works with, as reported in
/// `software.version` of the server's NodeInfo 2.1 document.
///
/// Raise this when the app starts to depend on a newer server. It applies to
/// new sign-ins and to a session restored at app start.
const List<int> kReleaseMinimumServerVersion = [0, 22, 0];

/// The minimum a build enforces: [kReleaseMinimumServerVersion] unless the
/// build sets `--dart-define=WANDERER_MIN_SERVER_VERSION=major.minor.patch`,
/// which exists for builds that talk to servers from before that release.
final List<int> kMinimumServerVersion = minimumServerVersionFrom(
  const String.fromEnvironment('WANDERER_MIN_SERVER_VERSION'),
);

/// The minimum version named by [defined], or [kReleaseMinimumServerVersion]
/// when it is not exactly three dot-separated numbers.
List<int> minimumServerVersionFrom(String defined) {
  final match = RegExp(r'^(\d+)\.(\d+)\.(\d+)$').firstMatch(defined);
  if (match == null) return kReleaseMinimumServerVersion;
  return [for (var i = 1; i <= 3; i++) int.parse(match.group(i)!)];
}

/// Thrown when signing in to a server whose wanderer version the app cannot
/// talk to — the backstop for a sign-in started before
/// [checkServerCompatibility] had answered for the selected server.
///
/// Without this check such a server fails somewhere inside the sign-in
/// round-trips — typically as a parse error on a response shape the app does
/// not know — which tells the user nothing about the actual cause.
class IncompatibleServerException implements Exception {
  /// The server's wanderer version, when it reports one. Servers predating
  /// NodeInfo do not.
  final String? serverVersion;

  const IncompatibleServerException([this.serverVersion]);

  @override
  String toString() =>
      'IncompatibleServerException: server version ${serverVersion ?? 'unknown'} '
      'is older than ${kMinimumServerVersion.join('.')}';
}

/// Parses the `major.minor.patch` prefix of [version], ignoring any
/// pre-release or build suffix. Returns null when there is none.
List<int>? _parseVersion(String version) {
  final match = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)').firstMatch(version);
  if (match == null) return null;
  return [for (var i = 1; i <= 3; i++) int.parse(match.group(i)!)];
}

bool _isAtLeast(List<int> version, List<int> minimum) {
  for (var i = 0; i < 3; i++) {
    if (version[i] != minimum[i]) return version[i] > minimum[i];
  }
  return true;
}

/// Whether a NodeInfo 2.1 answer comes from a compatible server: `true` or
/// `false` when that can be told, `null` when it cannot.
///
/// - A wanderer document decides by its `software.version`. One that does not
///   parse (a development build) is given the benefit of the doubt: having
///   NodeInfo at all already rules out the servers this check exists for.
/// - Any other successful answer, or a 404, is incompatible: a wanderer
///   server from before NodeInfo, or not a wanderer server.
/// - Any other status is undecided: a server or proxy error says nothing
///   about the version behind it.
bool? isCompatibleNodeInfo(
  int? statusCode,
  Object? data, {
  List<int>? minimum,
}) {
  final software = data is Map ? data['software'] : null;
  if (software is Map && software['name'] == 'wanderer') {
    final raw = software['version'];
    final version = raw is String ? _parseVersion(raw) : null;
    return version == null ||
        _isAtLeast(version, minimum ?? kMinimumServerVersion);
  }
  if (statusCode == 404) return false;
  if (statusCode != null && statusCode >= 200 && statusCode < 300) {
    return false;
  }
  return null;
}

/// What the app could find out about a server's compatibility.
class ServerCompatibility {
  /// `true` or `false` when that could be told, `null` when it could not
  /// (the server was unreachable or answered with an error).
  final bool? isCompatible;

  /// The server's wanderer version, when it reports one. Servers predating
  /// NodeInfo do not.
  final String? serverVersion;

  /// Whether the server can fetch terrain heights. False when it does not
  /// say.
  final bool terrainElevation;

  /// Whether the answer was a wanderer NodeInfo document. False for a server
  /// without NodeInfo, or one that is not a wanderer server.
  final bool isWanderer;

  const ServerCompatibility(
    this.isCompatible, [
    this.serverVersion,
    this.terrainElevation = false,
    this.isWanderer = true,
  ]);

  bool get isIncompatible => isCompatible == false;
}

/// Checks whether the wanderer server at [serverUrl] is compatible with the
/// app, by its NodeInfo 2.1 document.
///
/// Reads the document straight from its fixed wanderer path instead of
/// following the `/.well-known/nodeinfo` discovery link: that link is built
/// from the server's `ORIGIN`, which need not be the address the app reaches
/// it under (a LAN IP, a second domain).
Future<ServerCompatibility> checkServerCompatibility(
  Dio api,
  String serverUrl,
) async {
  final nodeInfoUrl = Uri.parse(serverUrl).resolve('/.well-known/nodeinfo/2.1');

  final Response<dynamic> response;
  try {
    response = await api.getUri(
      nodeInfoUrl,
      options: Options(validateStatus: (_) => true),
    );
  } on DioException {
    return const ServerCompatibility(null);
  }

  final data = response.data;
  final software = data is Map ? data['software'] : null;
  final version = software is Map ? software['version'] : null;
  final isWanderer = software is Map && software['name'] == 'wanderer';
  final metadata = data is Map ? data['metadata'] : null;
  final features = metadata is Map ? metadata['features'] : null;
  return ServerCompatibility(
    isCompatibleNodeInfo(response.statusCode, data),
    version is String ? version : null,
    features is Map && features['terrainElevation'] == true,
    isWanderer,
  );
}
