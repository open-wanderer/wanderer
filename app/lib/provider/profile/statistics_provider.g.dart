// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'statistics_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Every activity of the signed-in user, newest first.
///
/// Fetched once for all years: the screen needs to know which years there are,
/// and changing a filter then needs no request.

@ProviderFor(statisticsActivities)
final statisticsActivitiesProvider = StatisticsActivitiesProvider._();

/// Every activity of the signed-in user, newest first.
///
/// Fetched once for all years: the screen needs to know which years there are,
/// and changing a filter then needs no request.

final class StatisticsActivitiesProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<StatisticsActivity>>,
          List<StatisticsActivity>,
          FutureOr<List<StatisticsActivity>>
        >
    with
        $FutureModifier<List<StatisticsActivity>>,
        $FutureProvider<List<StatisticsActivity>> {
  /// Every activity of the signed-in user, newest first.
  ///
  /// Fetched once for all years: the screen needs to know which years there are,
  /// and changing a filter then needs no request.
  StatisticsActivitiesProvider._()
    : super(
        from: null,
        argument: null,
        retry: _noRetry,
        name: r'statisticsActivitiesProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$statisticsActivitiesHash();

  @$internal
  @override
  $FutureProviderElement<List<StatisticsActivity>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<StatisticsActivity>> create(Ref ref) {
    return statisticsActivities(ref);
  }
}

String _$statisticsActivitiesHash() =>
    r'd9008a13577f87eb5db65cf51eb39a3d504fb00a';

/// The routes of all activities by trail id, without the trails that have none.

@ProviderFor(statisticsRoutes)
final statisticsRoutesProvider = StatisticsRoutesProvider._();

/// The routes of all activities by trail id, without the trails that have none.

final class StatisticsRoutesProvider
    extends
        $FunctionalProvider<
          Map<String, List<Geographic>>,
          Map<String, List<Geographic>>,
          Map<String, List<Geographic>>
        >
    with $Provider<Map<String, List<Geographic>>> {
  /// The routes of all activities by trail id, without the trails that have none.
  StatisticsRoutesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'statisticsRoutesProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$statisticsRoutesHash();

  @$internal
  @override
  $ProviderElement<Map<String, List<Geographic>>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Map<String, List<Geographic>> create(Ref ref) {
    return statisticsRoutes(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<String, List<Geographic>> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<String, List<Geographic>>>(
        value,
      ),
    );
  }
}

String _$statisticsRoutesHash() => r'ebb8602c4642b8bd0f8bf7a2b6d8005515825e09';
