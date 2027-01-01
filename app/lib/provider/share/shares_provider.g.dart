// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'shares_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Everyone the trail or list [id] is shared with. Only its author sees all
/// of them. The changes throw when the server refuses them.

@ProviderFor(Shares)
final sharesProvider = SharesFamily._();

/// Everyone the trail or list [id] is shared with. Only its author sees all
/// of them. The changes throw when the server refuses them.
final class SharesProvider
    extends $AsyncNotifierProvider<Shares, List<ObjectShare>> {
  /// Everyone the trail or list [id] is shared with. Only its author sees all
  /// of them. The changes throw when the server refuses them.
  SharesProvider._({
    required SharesFamily super.from,
    required (ShareTarget, String) super.argument,
  }) : super(
         retry: null,
         name: r'sharesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$sharesHash();

  @override
  String toString() {
    return r'sharesProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  Shares create() => Shares();

  @override
  bool operator ==(Object other) {
    return other is SharesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$sharesHash() => r'8dcec0ac479e2d2d955c294b04a466d7855056d4';

/// Everyone the trail or list [id] is shared with. Only its author sees all
/// of them. The changes throw when the server refuses them.

final class SharesFamily extends $Family
    with
        $ClassFamilyOverride<
          Shares,
          AsyncValue<List<ObjectShare>>,
          List<ObjectShare>,
          FutureOr<List<ObjectShare>>,
          (ShareTarget, String)
        > {
  SharesFamily._()
    : super(
        retry: null,
        name: r'sharesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Everyone the trail or list [id] is shared with. Only its author sees all
  /// of them. The changes throw when the server refuses them.

  SharesProvider call(ShareTarget target, String id) =>
      SharesProvider._(argument: (target, id), from: this);

  @override
  String toString() => r'sharesProvider';
}

/// Everyone the trail or list [id] is shared with. Only its author sees all
/// of them. The changes throw when the server refuses them.

abstract class _$Shares extends $AsyncNotifier<List<ObjectShare>> {
  late final _$args = ref.$arg as (ShareTarget, String);
  ShareTarget get target => _$args.$1;
  String get id => _$args.$2;

  FutureOr<List<ObjectShare>> build(ShareTarget target, String id);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<AsyncValue<List<ObjectShare>>, List<ObjectShare>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<List<ObjectShare>>, List<ObjectShare>>,
              AsyncValue<List<ObjectShare>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args.$1, _$args.$2));
  }
}
