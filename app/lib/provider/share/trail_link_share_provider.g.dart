// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'trail_link_share_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The token that opens the trail [trailId] for everyone who has the link, or
/// null while there is none.

@ProviderFor(TrailLinkShare)
final trailLinkShareProvider = TrailLinkShareFamily._();

/// The token that opens the trail [trailId] for everyone who has the link, or
/// null while there is none.
final class TrailLinkShareProvider
    extends $AsyncNotifierProvider<TrailLinkShare, String?> {
  /// The token that opens the trail [trailId] for everyone who has the link, or
  /// null while there is none.
  TrailLinkShareProvider._({
    required TrailLinkShareFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'trailLinkShareProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$trailLinkShareHash();

  @override
  String toString() {
    return r'trailLinkShareProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  TrailLinkShare create() => TrailLinkShare();

  @override
  bool operator ==(Object other) {
    return other is TrailLinkShareProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$trailLinkShareHash() => r'478341d7b24590cdf9b13ea257a83461cd0c7913';

/// The token that opens the trail [trailId] for everyone who has the link, or
/// null while there is none.

final class TrailLinkShareFamily extends $Family
    with
        $ClassFamilyOverride<
          TrailLinkShare,
          AsyncValue<String?>,
          String?,
          FutureOr<String?>,
          String
        > {
  TrailLinkShareFamily._()
    : super(
        retry: null,
        name: r'trailLinkShareProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The token that opens the trail [trailId] for everyone who has the link, or
  /// null while there is none.

  TrailLinkShareProvider call(String trailId) =>
      TrailLinkShareProvider._(argument: trailId, from: this);

  @override
  String toString() => r'trailLinkShareProvider';
}

/// The token that opens the trail [trailId] for everyone who has the link, or
/// null while there is none.

abstract class _$TrailLinkShare extends $AsyncNotifier<String?> {
  late final _$args = ref.$arg as String;
  String get trailId => _$args;

  FutureOr<String?> build(String trailId);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<String?>, String?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<String?>, String?>,
              AsyncValue<String?>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}
