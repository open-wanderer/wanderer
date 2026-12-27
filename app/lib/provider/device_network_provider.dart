import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'device_network_provider.g.dart';

/// Native side: emits the phone's default network. The first event after
/// listening is the current state.
const EventChannel networkStateChannel = EventChannel(
  'com.openwanderer.wanderer/network_state',
);

/// The phone's default network.
///
/// [network] is an opaque id that changes when the phone switches networks and
/// is empty without a network. [unmeteredWifi] is true only for Wi-Fi or
/// Ethernet that the system does not treat as metered, expensive or
/// constrained.
typedef NetworkState = ({String network, bool unmeteredWifi});

/// The current default network, or null until the platform has reported one.
/// Null means unknown and is never treated as unmetered Wi-Fi.
///
/// Says nothing about reachability: `onlineStatusProvider` does.
@Riverpod(keepAlive: true)
class DeviceNetwork extends _$DeviceNetwork {
  @override
  NetworkState? build() {
    final subscription = networkStateChannel.receiveBroadcastStream().listen(
      _onEvent,
      onError: (Object error) {
        debugPrint('DeviceNetwork: network state stream error - $error');
      },
    );
    ref.onDispose(subscription.cancel);
    return null;
  }

  void _onEvent(Object? event) {
    if (event is! Map) return;
    final network = event['network'];
    final unmeteredWifi = event['unmeteredWifi'];
    if (network is! String || unmeteredWifi is! bool) return;
    state = (network: network, unmeteredWifi: unmeteredWifi);
  }
}
