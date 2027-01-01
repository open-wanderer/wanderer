import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/services/navigation_alert_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    calls = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'initialize' ? true : null;
    });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('clears what an app that was killed has left behind', () async {
    // Nothing was shown or prepared by this instance.
    await NavigationAlertService().clearAll();

    expect(calls.map((call) => call.method), [
      'initialize',
      'cancel',
      'cancel',
      'cancel',
    ]);
    expect(
      [for (final call in calls.skip(1)) (call.arguments as Map)['id']],
      [43, 44, 45],
    );
  });

  test('a failing plugin does not disturb the navigation', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(code: 'broken'),
    );

    await expectLater(NavigationAlertService().clearAll(), completes);
  });
}
