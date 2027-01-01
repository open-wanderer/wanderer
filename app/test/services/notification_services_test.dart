import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/services/download_notification_service.dart';
import 'package:wanderer/services/navigation_alert_service.dart';
import 'package:wanderer/services/notification_icon.dart';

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

  test('the icon exists and is kept in release builds', () {
    const res = 'android/app/src/main/res';
    expect(
      File('$res/drawable/$androidNotificationIcon.png').existsSync(),
      isTrue,
    );

    final keep = RegExp(r'tools:keep="([^"]*)"')
        .firstMatch(File('$res/raw/keep.xml').readAsStringSync())![1]!;
    expect(keep.split(','), contains('@drawable/$androidNotificationIcon'));
  });

  // The plugin rejects `initialize`, and with it every notification, when it
  // cannot find this icon.
  test('both services start the plugin with it', () async {
    await DownloadNotificationService().showProgress('Trail', 0, 0);
    await NavigationAlertService().showOffRoute(
      title: 'title',
      body: 'body',
      channelName: 'channel',
    );

    expect(calls.map((call) => call.method), [
      'initialize',
      'show',
      'initialize',
      'show',
    ]);
    for (final call in calls.where((call) => call.method == 'initialize')) {
      expect((call.arguments as Map)['defaultIcon'], androidNotificationIcon);
    }
  });

  test('a notification that fails does not stop a download', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(code: 'invalid_icon'),
    );
    final service = DownloadNotificationService();

    await expectLater(service.showProgress('Trail', 0, 0), completes);
    await expectLater(service.showSuccess('Trail'), completes);
    await expectLater(service.showError('Trail'), completes);
  });

  test('progress is limited to one update a second, results are not', () async {
    var now = DateTime.utc(2026);
    final service = DownloadNotificationService(now: () => now);
    List<Object?> bodies() => [
      for (final call in calls.where((call) => call.method == 'show'))
        (call.arguments as Map)['body'],
    ];

    for (var i = 0; i <= 100; i++) {
      now = now.add(const Duration(milliseconds: 25));
      await service.showProgress('Trail', i, 100);
    }
    await service.showSuccess('Trail');
    expect(bodies(), [
      'Downloading trail... 0%',
      'Downloading trail... 40%',
      'Downloading trail... 80%',
      'Saved for offline use',
    ]);

    // Another download right after starts at once, and so does a second one.
    calls.clear();
    await service.showProgress('Other', 0, 0);
    await service.showRegionProgress(7, 'Region', 'Downloading map… 0%', 0);
    expect(bodies(), ['Preparing download...', 'Downloading map… 0%']);
  });
}
