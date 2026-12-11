import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/models/map_style_sources.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/objectbox_store_provider.dart';
import 'package:wanderer/services/map_source_persistence.dart';

part 'map_style_sources_provider.g.dart';

/// Fetches `/map/style-sources` and writes the result through to app-private
/// storage. The proxy builds redirect targets from these templates, and an
/// offline cold start must know them with no network call available.
///
/// On a failed fetch it falls back to the persisted copy. A first-ever run
/// with no network and nothing persisted genuinely has no sources, so the
/// original error is rethrown rather than fabricated away.
@Riverpod(keepAlive: true)
class MapStyleSourcesNotifier extends _$MapStyleSourcesNotifier {
  @override
  Future<MapStyleSources> build() async {
    final api = ref.watch(apiProvider);
    try {
      final response = await api.get('/map/style-sources');
      final sources = MapStyleSources.fromJson(response.data);
      final store = ref.read(objectBoxProvider);
      writePersistedMapStyleSources(store, sources);
      return sources;
    } catch (error) {
      final store = ref.read(objectBoxProvider);
      final persisted = readPersistedMapStyleSources(store);
      if (persisted != null) return persisted;
      rethrow;
    }
  }
}

/// The sources, asked for again first when an earlier request left none (the
/// provider keeps its error for the whole session). Null when there are none
/// after [wait]. [read] and [invalidate] are those of a `Ref` or a
/// `WidgetRef`.
Future<MapStyleSources?> loadMapStyleSources({
  required T Function<T>(ProviderListenable<T> provider) read,
  required void Function(ProviderOrFamily provider) invalidate,
  Duration wait = const Duration(seconds: 10),
}) async {
  final current = read(mapStyleSourcesProvider);
  if (current.value == null && !current.isLoading) {
    invalidate(mapStyleSourcesProvider);
  }
  try {
    return await read(mapStyleSourcesProvider.future).timeout(wait);
  } catch (_) {
    return null;
  }
}
