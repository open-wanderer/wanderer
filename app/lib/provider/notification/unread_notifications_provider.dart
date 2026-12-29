import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';

part 'unread_notifications_provider.g.dart';

/// How many unread notifications the actor [actorId] has.
///
/// The server cannot push, so this is asked anew when the app comes to the
/// front, when the connection returns, and when the profile or the
/// notifications are opened or refreshed.
@riverpod
class UnreadNotifications extends _$UnreadNotifications {
  @override
  Future<int> build(String actorId) async {
    ref.listen(onlineStatusProvider, (wasOnline, isOnline) {
      if (wasOnline == false && isOnline) ref.invalidateSelf();
    });
    final response = await ref
        .watch(apiProvider)
        .get(
          '/notification',
          queryParameters: {
            'filter': "recipient='$actorId'&&seen=false",
            'page': 1,
            'perPage': 1,
          },
        );
    return response.data['totalItems'] as int? ?? 0;
  }
}
