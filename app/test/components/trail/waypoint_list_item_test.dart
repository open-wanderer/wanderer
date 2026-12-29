import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/components/trail/waypoint_list_item.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/waypoint.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/routes/photo_gallery_screen.dart';

class _SignedOut extends Auth {
  @override
  Future<UserEntity?> build() async => null;
}

void main() {
  final calls = <String>[];
  setUp(calls.clear);

  Future<void> pump(
    WidgetTester tester, {
    String name = 'Hut',
    double? distance = 2400,
    List<String> photos = const [],
  }) => tester.pumpWidget(
    ProviderScope(
      overrides: [
        authProvider.overrideWith(_SignedOut.new),
        unitProvider.overrideWithValue('metric'),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 328,
              child: WaypointListItem(
                waypoint: Waypoint(
                  id: '',
                  localKey: 'local-1-0',
                  name: name,
                  description: 'A long description ' * 10,
                  lat: 47.5,
                  lon: 11.25,
                  distanceFromStart: distance,
                  localPhotos: photos,
                  created: DateTime.utc(2026),
                  updated: DateTime.utc(2026),
                ),
                onEdit: () => calls.add('edit'),
                onDelete: () => calls.add('delete'),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('stays a compact row, whatever the waypoint carries', (
    tester,
  ) async {
    await pump(tester, name: 'A long name ' * 10, photos: ['/a.jpg', '/b.jpg']);

    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(WaypointListItem)).height, lessThan(90));
    expect(find.text('2'), findsOneWidget);
    expect(find.textContaining('2.4'), findsOneWidget);
  });

  testWidgets('falls back to a generic name and the coordinates', (
    tester,
  ) async {
    await pump(tester, name: '', distance: null);

    expect(find.text('Waypoint'), findsOneWidget);
    expect(find.text('47.50000, 11.25000'), findsOneWidget);
  });

  testWidgets('the row edits, the trash deletes, the photo opens', (
    tester,
  ) async {
    await pump(tester, photos: ['/a.jpg']);

    await tester.tap(find.text('Hut'));
    await tester.tap(find.byTooltip('Edit'));
    await tester.tap(find.byTooltip('Delete'));
    expect(calls, ['edit', 'edit', 'delete']);

    await tester.tapAt(
      tester.getTopLeft(find.byType(WaypointListItem)) + const Offset(36, 36),
    );
    await tester.pumpAndSettle();
    expect(find.byType(PhotoGalleryScreen), findsOneWidget);
    expect(calls, hasLength(3));
  });
}
