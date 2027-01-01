// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'draft_trails_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The signed-in account's drafts: finished recordings on this device that the
/// user has neither saved nor uploaded yet. The library screen is the only
/// list that shows them.
///
/// Watches [trailLibraryProvider] only to be re-read with it: every write that
/// creates, promotes or deletes a draft already invalidates the library, and so
/// does an account switch.

@ProviderFor(draftTrails)
final draftTrailsProvider = DraftTrailsProvider._();

/// The signed-in account's drafts: finished recordings on this device that the
/// user has neither saved nor uploaded yet. The library screen is the only
/// list that shows them.
///
/// Watches [trailLibraryProvider] only to be re-read with it: every write that
/// creates, promotes or deletes a draft already invalidates the library, and so
/// does an account switch.

final class DraftTrailsProvider
    extends $FunctionalProvider<List<Trail>, List<Trail>, List<Trail>>
    with $Provider<List<Trail>> {
  /// The signed-in account's drafts: finished recordings on this device that the
  /// user has neither saved nor uploaded yet. The library screen is the only
  /// list that shows them.
  ///
  /// Watches [trailLibraryProvider] only to be re-read with it: every write that
  /// creates, promotes or deletes a draft already invalidates the library, and so
  /// does an account switch.
  DraftTrailsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'draftTrailsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$draftTrailsHash();

  @$internal
  @override
  $ProviderElement<List<Trail>> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  List<Trail> create(Ref ref) {
    return draftTrails(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<Trail> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<Trail>>(value),
    );
  }
}

String _$draftTrailsHash() => r'5a56950040f433bdb372118857a3c28d0405e5a1';
