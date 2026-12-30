import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/components/trail/trail_card.dart';
import 'package:wanderer/components/trail/trail_panel.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/trail/trail_sync_provider.dart';

class _SignedIn extends Auth {
  @override
  UserEntity? build() => UserEntity(
    id: 'user-test-id',
    collectionId: 'users',
    collectionName: 'users',
    actorId: 'actor-id',
    username: 'tester',
    preferredUsername: 'tester',
    email: 'tester@example.com',
    iri: 'https://example.com/u/tester',
    serverUrl: 'https://example.com',
    created: DateTime(2024),
    updated: DateTime(2024),
    avatar: null,
  );
}

class _Online extends OnlineStatus {
  @override
  bool build() => true;
}

class _NoSync extends TrailSync {
  @override
  Set<String> build() => const {};
}

void main() {
  const username = 'an.unusually.long.username.for.a.hiker';
  final trail = Trail.empty().copyWith(
    name: 'Lake',
    domain: 'trails.and.summits.example.com',
    photos: const [],
    localPhotos: const [],
    category: null,
    expand: TrailExpand(
      author: Actor.mock().copyWith(
        id: 'author',
        username: username,
        preferredUsername: username,
        domain: 'trails.and.summits.example.com',
      ),
    ),
  );

  final controller = ScrollController();
  tearDownAll(controller.dispose);
  final surfaces = <String, Widget>{
    'trail page': TrailPanel(trail: trail, scrollController: controller),
    'trail card': SingleChildScrollView(child: TrailCard(trail: trail)),
  };

  for (final MapEntry(key: name, value: surface) in surfaces.entries) {
    testWidgets('a long author handle stays inside the $name', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(402, 874);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(_SignedIn.new),
            unitProvider.overrideWithValue('metric'),
            onlineStatusProvider.overrideWith(_Online.new),
            trailSyncProvider.overrideWith(_NoSync.new),
          ],
          child: MaterialApp(
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: surface),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      final handle = tester.getRect(find.textContaining(username));
      expect(handle.right, lessThanOrEqualTo(402));
    });
  }
}
