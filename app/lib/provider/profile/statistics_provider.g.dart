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
