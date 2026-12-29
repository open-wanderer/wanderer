// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'unread_notifications_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// How many unread notifications the actor [actorId] has.
///
/// The server cannot push, so this is asked anew when the app comes to the
/// front, when the connection returns, and when the profile or the
/// notifications are opened or refreshed.

@ProviderFor(UnreadNotifications)
final unreadNotificationsProvider = UnreadNotificationsFamily._();

/// How many unread notifications the actor [actorId] has.
///
/// The server cannot push, so this is asked anew when the app comes to the
/// front, when the connection returns, and when the profile or the
/// notifications are opened or refreshed.
final class UnreadNotificationsProvider
    extends $AsyncNotifierProvider<UnreadNotifications, int> {
  /// How many unread notifications the actor [actorId] has.
  ///
  /// The server cannot push, so this is asked anew when the app comes to the
  /// front, when the connection returns, and when the profile or the
  /// notifications are opened or refreshed.
  UnreadNotificationsProvider._({
    required UnreadNotificationsFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'unreadNotificationsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$unreadNotificationsHash();

  @override
  String toString() {
    return r'unreadNotificationsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  UnreadNotifications create() => UnreadNotifications();

  @override
  bool operator ==(Object other) {
    return other is UnreadNotificationsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$unreadNotificationsHash() =>
    r'03de7079efe3ef3fbe68e5a5a8c58a068a571b36';

/// How many unread notifications the actor [actorId] has.
///
/// The server cannot push, so this is asked anew when the app comes to the
/// front, when the connection returns, and when the profile or the
/// notifications are opened or refreshed.

final class UnreadNotificationsFamily extends $Family
    with
        $ClassFamilyOverride<
          UnreadNotifications,
          AsyncValue<int>,
          int,
          FutureOr<int>,
          String
        > {
  UnreadNotificationsFamily._()
    : super(
        retry: null,
        name: r'unreadNotificationsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// How many unread notifications the actor [actorId] has.
  ///
  /// The server cannot push, so this is asked anew when the app comes to the
  /// front, when the connection returns, and when the profile or the
  /// notifications are opened or refreshed.

  UnreadNotificationsProvider call(String actorId) =>
      UnreadNotificationsProvider._(argument: actorId, from: this);

  @override
  String toString() => r'unreadNotificationsProvider';
}

/// How many unread notifications the actor [actorId] has.
///
/// The server cannot push, so this is asked anew when the app comes to the
/// front, when the connection returns, and when the profile or the
/// notifications are opened or refreshed.

abstract class _$UnreadNotifications extends $AsyncNotifier<int> {
  late final _$args = ref.$arg as String;
  String get actorId => _$args;

  FutureOr<int> build(String actorId);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<int>, int>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<int>, int>,
              AsyncValue<int>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}
