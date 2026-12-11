// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'glyph_sprite_cache_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The one shared app-wide glyph/sprite cache.
///
/// [warm] fetches every glyph range for the 4 whitelisted fontstacks plus both
/// light and dark sprite sheets into `<app-docs>/map_cache`. It can be called
/// again after a failure, can be cancelled, and is idempotent: files already
/// on disk are skipped, and once the set is complete a marker file lets later
/// calls end without looking at a single file. Every local path is built via
/// the path-safety helpers in `map_cache_path.dart`, so no operator-controlled
/// token is ever concatenated into a path.

@ProviderFor(GlyphSpriteCache)
final glyphSpriteCacheProvider = GlyphSpriteCacheProvider._();

/// The one shared app-wide glyph/sprite cache.
///
/// [warm] fetches every glyph range for the 4 whitelisted fontstacks plus both
/// light and dark sprite sheets into `<app-docs>/map_cache`. It can be called
/// again after a failure, can be cancelled, and is idempotent: files already
/// on disk are skipped, and once the set is complete a marker file lets later
/// calls end without looking at a single file. Every local path is built via
/// the path-safety helpers in `map_cache_path.dart`, so no operator-controlled
/// token is ever concatenated into a path.
final class GlyphSpriteCacheProvider
    extends $NotifierProvider<GlyphSpriteCache, void> {
  /// The one shared app-wide glyph/sprite cache.
  ///
  /// [warm] fetches every glyph range for the 4 whitelisted fontstacks plus both
  /// light and dark sprite sheets into `<app-docs>/map_cache`. It can be called
  /// again after a failure, can be cancelled, and is idempotent: files already
  /// on disk are skipped, and once the set is complete a marker file lets later
  /// calls end without looking at a single file. Every local path is built via
  /// the path-safety helpers in `map_cache_path.dart`, so no operator-controlled
  /// token is ever concatenated into a path.
  GlyphSpriteCacheProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'glyphSpriteCacheProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$glyphSpriteCacheHash();

  @$internal
  @override
  GlyphSpriteCache create() => GlyphSpriteCache();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$glyphSpriteCacheHash() => r'c4f99b9deb7b905451f4cef4458a6b3524c8f22b';

/// The one shared app-wide glyph/sprite cache.
///
/// [warm] fetches every glyph range for the 4 whitelisted fontstacks plus both
/// light and dark sprite sheets into `<app-docs>/map_cache`. It can be called
/// again after a failure, can be cancelled, and is idempotent: files already
/// on disk are skipped, and once the set is complete a marker file lets later
/// calls end without looking at a single file. Every local path is built via
/// the path-safety helpers in `map_cache_path.dart`, so no operator-controlled
/// token is ever concatenated into a path.

abstract class _$GlyphSpriteCache extends $Notifier<void> {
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
