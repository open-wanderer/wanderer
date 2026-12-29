// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'platform_brightness_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Whether the phone is currently in light or dark mode.
///
/// Changes are taken over only while the app is in the foreground, and caught
/// up on when it comes back: iOS briefly flips the mode of every app it sends
/// to the background to take a snapshot in both.

@ProviderFor(PlatformBrightness)
final platformBrightnessProvider = PlatformBrightnessProvider._();

/// Whether the phone is currently in light or dark mode.
///
/// Changes are taken over only while the app is in the foreground, and caught
/// up on when it comes back: iOS briefly flips the mode of every app it sends
/// to the background to take a snapshot in both.
final class PlatformBrightnessProvider
    extends $NotifierProvider<PlatformBrightness, Brightness> {
  /// Whether the phone is currently in light or dark mode.
  ///
  /// Changes are taken over only while the app is in the foreground, and caught
  /// up on when it comes back: iOS briefly flips the mode of every app it sends
  /// to the background to take a snapshot in both.
  PlatformBrightnessProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'platformBrightnessProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$platformBrightnessHash();

  @$internal
  @override
  PlatformBrightness create() => PlatformBrightness();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Brightness value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Brightness>(value),
    );
  }
}

String _$platformBrightnessHash() =>
    r'4e8859ddd16a4606eb467762e317ba4ddb6a070a';

/// Whether the phone is currently in light or dark mode.
///
/// Changes are taken over only while the app is in the foreground, and caught
/// up on when it comes back: iOS briefly flips the mode of every app it sends
/// to the background to take a snapshot in both.

abstract class _$PlatformBrightness extends $Notifier<Brightness> {
  Brightness build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Brightness, Brightness>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Brightness, Brightness>,
              Brightness,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
