import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/util/pb_filter.dart';

part 'trail_link_share_provider.g.dart';

/// The token that opens the trail [trailId] for everyone who has the link, or
/// null while there is none.
@riverpod
class TrailLinkShare extends _$TrailLinkShare {
  static const _path = '/trail-link-share';

  List<String> _ids = const [];

  @override
  Future<String?> build(String trailId) async {
    final response = await ref
        .watch(apiProvider)
        .get(
          _path,
          queryParameters: {
            'filter': "trail='${escapePbFilterValue(trailId)}'",
            'perPage': -1,
          },
        );
    final List<dynamic> items = response.data['items'] ?? const [];
    _ids = [for (final item in items) item['id'] as String];
    return items.isEmpty ? null : items.first['token'] as String;
  }

  /// Throws when the server refuses the change. Links made before [enabled]
  /// was turned off stop working for good: a new one gets another token.
  Future<void> setEnabled(bool enabled) async {
    final link = ref.keepAlive();
    try {
      final api = ref.read(apiProvider);
      if (enabled) {
        final response = await api.put(
          _path,
          data: {'trail': trailId, 'permission': 'view'},
        );
        _ids = [response.data['id'] as String];
        state = AsyncData(response.data['token'] as String);
      } else {
        for (final id in _ids) {
          await api.delete('$_path/$id');
        }
        _ids = const [];
        state = const AsyncData(null);
      }
    } finally {
      link.close();
    }
  }
}
