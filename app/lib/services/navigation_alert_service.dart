import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:wanderer/services/notification_icon.dart';

/// Notifications that have to reach a user whose phone is in a pocket.
///
/// Each kind has its own Android channel, because the user can mute channels one
/// by one and Android fixes a channel's vibration when it is first created.
///
/// Best-effort throughout: a missing permission or a failing plugin must never
/// disturb the navigation itself.
class NavigationAlertService {
  static const _offRouteId = 43;
  static const _offRouteChannelId = 'off_route';
  static const _arrivalId = 44;
  static const _arrivalChannelId = 'arrival';
  static const _turnId = 45;
  static const _turnChannelId = 'turn_cues';

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  /// Asks iOS for permission. Call while the app is open. Android's permission
  /// is requested by `TraceletPositionSource`.
  Future<void> prepare() async {
    try {
      await _ensureInitialized();
      // With sound: iOS only vibrates for notifications that have one.
      await _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, sound: true);
    } catch (e) {
      debugPrint('NavigationAlertService: prepare failed — $e');
    }
  }

  Future<void> showOffRoute({
    required String title,
    required String body,
    required String channelName,
  }) => _show(_offRouteId, _offRouteChannelId, channelName, title, body);

  Future<void> clearOffRoute() => _clear(_offRouteId);

  Future<void> showArrival({
    required String title,
    required String body,
    required String channelName,
  }) => _show(_arrivalId, _arrivalChannelId, channelName, title, body);

  /// Replaces the cue for an earlier turn.
  Future<void> showTurn({
    required String title,
    required String body,
    required String channelName,
  }) => _show(_turnId, _turnChannelId, channelName, title, body);

  Future<void> clearTurn() => _clear(_turnId);

  Future<void> clearAll() async {
    await _clear(_offRouteId);
    await _clear(_arrivalId);
    await _clear(_turnId);
  }

  Future<void> _show(
    int id,
    String channelId,
    String channelName,
    String title,
    String body,
  ) async {
    try {
      await _ensureInitialized();
      await _plugin.show(
        id,
        title,
        body,
        NotificationDetails(
          android: AndroidNotificationDetails(
            channelId,
            channelName,
            icon: androidNotificationIcon,
            importance: Importance.high,
            priority: Priority.high,
            category: AndroidNotificationCategory.navigation,
          ),
          iOS: const DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: false,
            presentSound: true,
          ),
        ),
      );
    } catch (e) {
      debugPrint('NavigationAlertService: $channelId failed — $e');
    }
  }

  Future<void> _clear(int id) async {
    try {
      // Also reaches notifications left by an app that was killed.
      await _ensureInitialized();
      await _plugin.cancel(id);
    } catch (e) {
      debugPrint('NavigationAlertService: clearing $id failed — $e');
    }
  }

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    await _plugin.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings(androidNotificationIcon),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
    );
    _initialized = true;
  }
}
