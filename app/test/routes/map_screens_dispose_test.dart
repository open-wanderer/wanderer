import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/models/category.dart';
import 'package:wanderer/models/settings.dart';
import 'package:wanderer/models/subcategory.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/foreground_position_stream_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/profile/profile_provider.dart';
import 'package:wanderer/provider/settings_provider.dart';
import 'package:wanderer/provider/trail/category_provider.dart';
import 'package:wanderer/provider/trail/subcategory_provider.dart';
import 'package:wanderer/provider/trail/trail_filter_provider.dart';
import 'package:wanderer/routes/map_screen.dart';
import 'package:wanderer/routes/profile_trail_map_screen.dart';
import 'package:wanderer/util/trail/offline_filter_bounds.dart';

/// Never delivers a fix, and counts who holds the receiver.
class _Gps extends ForegroundPositionStream {
  int acquired = 0;
  int released = 0;

  @override
  Stream<LocationMarkerPosition?> build() =>
      const Stream<LocationMarkerPosition?>.empty();

  @override
  void acquire() => acquired++;

  @override
  void release() => released++;
}

/// Offline, the screens show a placeholder instead of the native map.
class _Offline extends OnlineStatus {
  @override
  bool build() => false;
}

class _SignedOut extends Auth {
  @override
  Future<UserEntity?> build() async => null;
}

class _NoSettings extends SettingsNotifier {
  @override
  Settings? build() => null;
}

class _Filter extends TrailFilterNotifier {
  @override
  Future<TrailFilter> build(String filterId) async =>
      buildDefaultTrailFilter(kOfflineTrailFilterValues);
}

class _Categories extends CategoryNotifier {
  @override
  Future<List<Category>> build() async => const [];
}

class _Subcategories extends SubcategoryNotifier {
  @override
  List<Subcategory> build() => const [];
}

class _Profile extends ProfileNotifier {
  @override
  Future<Actor> build(String handle) async => Actor.mock();
}

void main() {
  Future<void> pump(WidgetTester tester, Widget screen, _Gps gps) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(402, 874);
    addTearDown(tester.view.reset);

    Widget app(Widget home) => ProviderScope(
      overrides: [
        foregroundPositionStreamProvider.overrideWith(() => gps),
        onlineStatusProvider.overrideWith(_Offline.new),
        authProvider.overrideWith(_SignedOut.new),
        settingsProvider.overrideWith(_NoSettings.new),
        unitProvider.overrideWithValue('metric'),
        trailFilterProvider('map').overrideWith(_Filter.new),
        trailFilterProvider('profile_trail_@anna').overrideWith(_Filter.new),
        profileProvider('@anna').overrideWith(_Profile.new),
        categoryProvider.overrideWith(_Categories.new),
        subcategoryProvider.overrideWith(_Subcategories.new),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: home),
      ),
    );

    await tester.pumpWidget(app(screen));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(app(const SizedBox()));
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('leaving the map before the first fix releases the GPS', (
    tester,
  ) async {
    final gps = _Gps();
    await pump(tester, const MapScreen(), gps);

    expect(tester.takeException(), isNull);
    expect(gps.acquired, 1);
    expect(gps.released, 1);
  });

  testWidgets('leaving the map of a profile does not throw', (tester) async {
    await pump(tester, const ProfileTrailMapScreen(handle: '@anna'), _Gps());
    expect(tester.takeException(), isNull);
  });
}
