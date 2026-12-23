// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'content_refresh_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The signal that open screens load what they show again. A block or unblock
/// made in the app and the return to the foreground raise it; the number only
/// tells that it fired.

@ProviderFor(ContentRefresh)
final contentRefreshProvider = ContentRefreshProvider._();

/// The signal that open screens load what they show again. A block or unblock
/// made in the app and the return to the foreground raise it; the number only
/// tells that it fired.
final class ContentRefreshProvider
    extends $NotifierProvider<ContentRefresh, int> {
  /// The signal that open screens load what they show again. A block or unblock
  /// made in the app and the return to the foreground raise it; the number only
  /// tells that it fired.
  ContentRefreshProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'contentRefreshProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$contentRefreshHash();

  @$internal
  @override
  ContentRefresh create() => ContentRefresh();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(int value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<int>(value),
    );
  }
}

String _$contentRefreshHash() => r'2398b5af8edbc56a59cc7b761896bb75e0e35ec9';

/// The signal that open screens load what they show again. A block or unblock
/// made in the app and the return to the foreground raise it; the number only
/// tells that it fired.

abstract class _$ContentRefresh extends $Notifier<int> {
  int build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<int, int>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<int, int>,
              int,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Loads what open screens show again whenever [ContentRefresh] fires. It
/// holds no value; the app keeps it active for the whole session.
///
/// Invalidating a family reaches every member that is in use, and a provider
/// that nobody uses is not built by an invalidation. A provider that holds an
/// answer keeps it while the new one is on its way and when it fails, so a
/// screen shows what it had until the server's answer replaces it.

@ProviderFor(contentRefetch)
final contentRefetchProvider = ContentRefetchProvider._();

/// Loads what open screens show again whenever [ContentRefresh] fires. It
/// holds no value; the app keeps it active for the whole session.
///
/// Invalidating a family reaches every member that is in use, and a provider
/// that nobody uses is not built by an invalidation. A provider that holds an
/// answer keeps it while the new one is on its way and when it fails, so a
/// screen shows what it had until the server's answer replaces it.

final class ContentRefetchProvider extends $FunctionalProvider<void, void, void>
    with $Provider<void> {
  /// Loads what open screens show again whenever [ContentRefresh] fires. It
  /// holds no value; the app keeps it active for the whole session.
  ///
  /// Invalidating a family reaches every member that is in use, and a provider
  /// that nobody uses is not built by an invalidation. A provider that holds an
  /// answer keeps it while the new one is on its way and when it fails, so a
  /// screen shows what it had until the server's answer replaces it.
  ContentRefetchProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'contentRefetchProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$contentRefetchHash();

  @$internal
  @override
  $ProviderElement<void> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  void create(Ref ref) {
    return contentRefetch(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$contentRefetchHash() => r'4d4be900840745457a9d8889ff6336200f99c72b';
