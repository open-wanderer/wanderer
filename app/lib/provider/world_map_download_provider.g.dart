// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'world_map_download_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Decides when the world archive is downloaded. It is fetched silently, once
/// per device, while a user is signed in and the phone's default network is
/// unmetered Wi-Fi or Ethernet. It has no visible state.
///
/// Leaving those conditions cancels the running request; the bytes received so
/// far stay on disk.

@ProviderFor(WorldMapDownload)
final worldMapDownloadProvider = WorldMapDownloadProvider._();

/// Decides when the world archive is downloaded. It is fetched silently, once
/// per device, while a user is signed in and the phone's default network is
/// unmetered Wi-Fi or Ethernet. It has no visible state.
///
/// Leaving those conditions cancels the running request; the bytes received so
/// far stay on disk.
final class WorldMapDownloadProvider
    extends $NotifierProvider<WorldMapDownload, void> {
  /// Decides when the world archive is downloaded. It is fetched silently, once
  /// per device, while a user is signed in and the phone's default network is
  /// unmetered Wi-Fi or Ethernet. It has no visible state.
  ///
  /// Leaving those conditions cancels the running request; the bytes received so
  /// far stay on disk.
  WorldMapDownloadProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'worldMapDownloadProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$worldMapDownloadHash();

  @$internal
  @override
  WorldMapDownload create() => WorldMapDownload();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$worldMapDownloadHash() => r'd91ccbf19eed471799e9f202710a2971512f8242';

/// Decides when the world archive is downloaded. It is fetched silently, once
/// per device, while a user is signed in and the phone's default network is
/// unmetered Wi-Fi or Ethernet. It has no visible state.
///
/// Leaving those conditions cancels the running request; the bytes received so
/// far stay on disk.

abstract class _$WorldMapDownload extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
