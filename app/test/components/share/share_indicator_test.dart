import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/components/share/share_indicator.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/trail_share.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';

class _SignedIn extends Auth {
  @override
  Future<UserEntity?> build() async => UserEntity(
    id: 'user',
    collectionId: '',
    collectionName: 'users',
    actorId: 'me',
    username: 'me',
    preferredUsername: 'me',
    email: '',
    iri: '',
    serverUrl: 'http://localhost',
    created: DateTime(2026),
    updated: DateTime(2026),
  );
}

class _Online extends OnlineStatus {
  @override
  bool build() => true;
}

void main() {
  Future<void> pump(
    WidgetTester tester, {
    required String author,
    String? sharedWith,
    TrailPermission permission = TrailPermission.view,
  }) async {
    final trail = Trail.mock().copyWith(
      id: 't',
      author: author,
      expand: TrailExpand(
        author: Actor.mock().copyWith(id: author, username: author),
        trailShareViaTrail: [
          if (sharedWith != null)
            TrailShare(actor: sharedWith, trail: 't', permission: permission),
        ],
      ),
    );
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) =>
              Scaffold(body: Center(child: ShareIndicator.trail(trail))),
        ),
        GoRoute(
          path: '/trail/t/share',
          builder: (_, _) => const Text('share page'),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_SignedIn.new),
          onlineStatusProvider.overrideWith(_Online.new),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('takes no room while nothing is shared', (tester) async {
    await pump(tester, author: 'me');
    expect(tester.getSize(find.byType(ShareIndicator)), Size.zero);
  });

  testWidgets('takes the author to the share page', (tester) async {
    await pump(tester, author: 'me', sharedWith: 'anna');
    await tester.tap(find.byType(ShareIndicator));
    await tester.pumpAndSettle();
    expect(find.text('share page'), findsOneWidget);
  });

  testWidgets('tells others who shared it and what they may do', (
    tester,
  ) async {
    for (final (permission, text) in [
      (TrailPermission.view, 'Shared by lena. You can view it.'),
      (TrailPermission.edit, 'Shared by lena. You can edit it.'),
    ]) {
      await tester.pumpWidget(const SizedBox());
      await pump(
        tester,
        author: 'lena',
        sharedWith: 'me',
        permission: permission,
      );
      await tester.tap(find.byType(ShareIndicator));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(text), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 1));
    }
  });
}
