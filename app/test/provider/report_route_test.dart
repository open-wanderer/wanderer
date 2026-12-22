// Builds the real router and asks it for the report route with and without
// the target the form needs.

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/models/report.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/router_provider.dart';

import 'moderation/moderation_test_server.dart';

class _StubAuth extends Auth {
  @override
  Future<UserEntity?> build() async => UserEntity(
    id: 'user-me',
    collectionId: 'users',
    collectionName: 'users',
    actorId: 'actor-me',
    username: 'tester',
    preferredUsername: 'tester',
    email: 'tester@example.com',
    iri: 'https://example.test/u/tester',
    serverUrl: 'https://example.test',
    created: DateTime(2024),
    updated: DateTime(2024),
  );
}

void main() {
  late ProviderContainer container;

  setUp(() async {
    container = ProviderContainer(
      overrides: [authProvider.overrideWith(_StubAuth.new)],
    );
    addTearDown(container.dispose);
    await container.read(authProvider.future);
  });

  Future<String?> redirectFor(WidgetTester tester, Object? extra) async {
    await tester.pumpWidget(const SizedBox());
    final router = container.read(routerProvider);
    final route = router.configuration.routes.whereType<GoRoute>().firstWhere(
      (r) => r.path == '/report',
    );
    final state = GoRouterState(
      router.configuration,
      uri: Uri.parse('/report'),
      matchedLocation: '/report',
      fullPath: '/report',
      pathParameters: const {},
      pageKey: const ValueKey('report'),
      extra: extra,
    );
    final redirect = await route.redirect!(
      tester.element(find.byType(SizedBox)),
      state,
    );
    await tester.pump(const Duration(milliseconds: 1));
    return redirect;
  }

  testWidgets('leads to the map without a target', (tester) async {
    expect(await redirectFor(tester, null), '/map');
  });

  testWidgets('leads to the map for an extra that is not a target', (
    tester,
  ) async {
    expect(await redirectFor(tester, 'trail'), '/map');
  });

  testWidgets('stays on the report for a target', (tester) async {
    final target = ReportTarget.trail(
      Trail.empty().copyWith(
        id: 'trail0000000001',
        name: 'Ridge walk',
        expand: TrailExpand(
          author: Actor.fromJson(
            const TestActor(id: 'actor-bob', preferredUsername: 'bob').toJson(),
          ),
        ),
      ),
    )!;

    expect(await redirectFor(tester, target), isNull);
  });
}
