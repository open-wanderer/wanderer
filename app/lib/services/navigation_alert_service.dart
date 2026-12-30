import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:wanderer/services/notification_icon.dart';

/// Notifications that have to reach a user whose phone is in a pocket.
///
/// They have their own Android channel, because the user can mute channels one
/// by one and Android fixes a channel's vibration when it is first created.
///
/// Best-effort throughout: a missing permission or a failing plugin must never
/// disturb the navigation itself.
class NavigationAlertService {
  static const _offRouteId = 43;
  static const _offRouteChannelId = 'off_route';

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
  }) async {
    try {
      await _ensureInitialized();
      await _plugin.show(
        _offRouteId,
        title,
        body,
        NotificationDetails(
          android: AndroidNotificationDetails(
            _offRouteChannelId,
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
      debugPrint('NavigationAlertService: showOffRoute failed — $e');
    }
  }

  Future<void> clearOffRoute() async {
    if (!_initialized) return;
    try {
      await _plugin.cancel(_offRouteId);
    } catch (e) {
      debugPrint('NavigationAlertService: clearOffRoute failed — $e');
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
