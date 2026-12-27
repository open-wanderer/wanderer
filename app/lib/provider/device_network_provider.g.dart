// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'device_network_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The current default network, or null until the platform has reported one.
/// Null means unknown and is never treated as unmetered Wi-Fi.
///
/// Says nothing about reachability: `onlineStatusProvider` does.

@ProviderFor(DeviceNetwork)
final deviceNetworkProvider = DeviceNetworkProvider._();

/// The current default network, or null until the platform has reported one.
/// Null means unknown and is never treated as unmetered Wi-Fi.
///
/// Says nothing about reachability: `onlineStatusProvider` does.
final class DeviceNetworkProvider
    extends $NotifierProvider<DeviceNetwork, NetworkState?> {
  /// The current default network, or null until the platform has reported one.
  /// Null means unknown and is never treated as unmetered Wi-Fi.
  ///
  /// Says nothing about reachability: `onlineStatusProvider` does.
  DeviceNetworkProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'deviceNetworkProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$deviceNetworkHash();

  @$internal
  @override
  DeviceNetwork create() => DeviceNetwork();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(NetworkState? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<NetworkState?>(value),
    );
  }
}

String _$deviceNetworkHash() => r'896d8ca551bdc2323040168f72b306fe5d1c31d3';

/// The current default network, or null until the platform has reported one.
/// Null means unknown and is never treated as unmetered Wi-Fi.
///
/// Says nothing about reachability: `onlineStatusProvider` does.

abstract class _$DeviceNetwork extends $Notifier<NetworkState?> {
  NetworkState? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<NetworkState?, NetworkState?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<NetworkState?, NetworkState?>,
              NetworkState?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
