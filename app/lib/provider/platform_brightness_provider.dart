import 'package:flutter/widgets.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'platform_brightness_provider.g.dart';

/// Whether the phone is currently in light or dark mode.
///
/// Changes are taken over only while the app is in the foreground, and caught
/// up on when it comes back: iOS briefly flips the mode of every app it sends
/// to the background to take a snapshot in both.
@Riverpod(keepAlive: true)
class PlatformBrightness extends _$PlatformBrightness
    with WidgetsBindingObserver {
  @override
  Brightness build() {
    final binding = WidgetsBinding.instance..addObserver(this);
    ref.onDispose(() => binding.removeObserver(this));
    return binding.platformDispatcher.platformBrightness;
  }

  @override
  void didChangePlatformBrightness() => _update();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _update();

  void _update() {
    final binding = WidgetsBinding.instance;
    final lifecycle = binding.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    state = binding.platformDispatcher.platformBrightness;
  }
}
