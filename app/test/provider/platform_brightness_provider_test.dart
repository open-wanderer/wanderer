import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/provider/platform_brightness_provider.dart';

void main() {
  testWidgets('follows the phone in the foreground, ignores the background', (
    tester,
  ) async {
    final platform = tester.platformDispatcher
      ..platformBrightnessTestValue = Brightness.light;
    addTearDown(platform.clearPlatformBrightnessTestValue);
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    final container = ProviderContainer();
    addTearDown(container.dispose);
    Brightness read() => container.read(platformBrightnessProvider);

    expect(read(), Brightness.light);
    platform.platformBrightnessTestValue = Brightness.dark;
    expect(read(), Brightness.dark);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    platform.platformBrightnessTestValue = Brightness.light;
    expect(read(), Brightness.dark);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(read(), Brightness.light);
  });
}
