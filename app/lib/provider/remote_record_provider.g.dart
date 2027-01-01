// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'remote_record_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The id under which this server stores the record [id] of the author
/// [handle] on another instance. [collection] is `trail` or `list`.
///
/// The server fetches the record from the other instance when it holds no copy
/// yet, so the returned id can be used like that of any local record.

@ProviderFor(remoteRecordId)
final remoteRecordIdProvider = RemoteRecordIdFamily._();

/// The id under which this server stores the record [id] of the author
/// [handle] on another instance. [collection] is `trail` or `list`.
///
/// The server fetches the record from the other instance when it holds no copy
/// yet, so the returned id can be used like that of any local record.

final class RemoteRecordIdProvider
    extends $FunctionalProvider<AsyncValue<String>, String, FutureOr<String>>
    with $FutureModifier<String>, $FutureProvider<String> {
  /// The id under which this server stores the record [id] of the author
  /// [handle] on another instance. [collection] is `trail` or `list`.
  ///
  /// The server fetches the record from the other instance when it holds no copy
  /// yet, so the returned id can be used like that of any local record.
  RemoteRecordIdProvider._({
    required RemoteRecordIdFamily super.from,
    required (String, String, String) super.argument,
  }) : super(
         retry: null,
         name: r'remoteRecordIdProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$remoteRecordIdHash();

  @override
  String toString() {
    return r'remoteRecordIdProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $FutureProviderElement<String> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<String> create(Ref ref) {
    final argument = this.argument as (String, String, String);
    return remoteRecordId(ref, argument.$1, argument.$2, argument.$3);
  }

  @override
  bool operator ==(Object other) {
    return other is RemoteRecordIdProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$remoteRecordIdHash() => r'02dc878744edc7d0461b44fb7c3eb15dba21f9da';

/// The id under which this server stores the record [id] of the author
/// [handle] on another instance. [collection] is `trail` or `list`.
///
/// The server fetches the record from the other instance when it holds no copy
/// yet, so the returned id can be used like that of any local record.

final class RemoteRecordIdFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<String>, (String, String, String)> {
  RemoteRecordIdFamily._()
    : super(
        retry: null,
        name: r'remoteRecordIdProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The id under which this server stores the record [id] of the author
  /// [handle] on another instance. [collection] is `trail` or `list`.
  ///
  /// The server fetches the record from the other instance when it holds no copy
  /// yet, so the returned id can be used like that of any local record.

  RemoteRecordIdProvider call(String collection, String id, String handle) =>
      RemoteRecordIdProvider._(argument: (collection, id, handle), from: this);

  @override
  String toString() => r'remoteRecordIdProvider';
}
