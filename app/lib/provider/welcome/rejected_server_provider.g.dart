// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'rejected_server_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Carries the server of a forced sign-out to the welcome screen, which
/// shows why the user is there.
///
/// Held in memory only: after the next app start nobody is signed in and the
/// welcome screen works as usual. It is set by the sign-out itself and is not
/// account data, so it stays out of the account-scoped providers.

@ProviderFor(RejectedServer)
final rejectedServerProvider = RejectedServerProvider._();

/// Carries the server of a forced sign-out to the welcome screen, which
/// shows why the user is there.
///
/// Held in memory only: after the next app start nobody is signed in and the
/// welcome screen works as usual. It is set by the sign-out itself and is not
/// account data, so it stays out of the account-scoped providers.
final class RejectedServerProvider
    extends $NotifierProvider<RejectedServer, RejectedServerState?> {
  /// Carries the server of a forced sign-out to the welcome screen, which
  /// shows why the user is there.
  ///
  /// Held in memory only: after the next app start nobody is signed in and the
  /// welcome screen works as usual. It is set by the sign-out itself and is not
  /// account data, so it stays out of the account-scoped providers.
  RejectedServerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'rejectedServerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$rejectedServerHash();

  @$internal
  @override
  RejectedServer create() => RejectedServer();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(RejectedServerState? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<RejectedServerState?>(value),
    );
  }
}

String _$rejectedServerHash() => r'6896a6c77000addf2d2bc6fa24fb7761427088d0';

/// Carries the server of a forced sign-out to the welcome screen, which
/// shows why the user is there.
///
/// Held in memory only: after the next app start nobody is signed in and the
/// welcome screen works as usual. It is set by the sign-out itself and is not
/// account data, so it stays out of the account-scoped providers.

abstract class _$RejectedServer extends $Notifier<RejectedServerState?> {
  RejectedServerState? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<RejectedServerState?, RejectedServerState?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<RejectedServerState?, RejectedServerState?>,
              RejectedServerState?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
