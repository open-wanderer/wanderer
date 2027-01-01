import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/actions/confirm_discard_trail.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/i18n/app_localizations_en.dart';
import 'package:wanderer/models/trail_sync_state.dart';

void main() {
  final l10n = AppLocalizationsEn();

  group('discardTrailMessage', () {
    test('says that a recording stays as a draft', () {
      expect(
        discardTrailMessage(l10n, syncState: TrailSyncState.draft, saved: true),
        l10n.discard_draft_changes_confirm,
      );
    });

    test('asks only about the changes to a stored trail', () {
      for (final state in [TrailSyncState.pending, TrailSyncState.synced]) {
        expect(
          discardTrailMessage(l10n, syncState: state, saved: true),
          l10n.discard_trail_changes_confirm,
        );
      }
    });

    test('asks about the trail itself when it is stored nowhere', () {
      expect(
        discardTrailMessage(
          l10n,
          syncState: TrailSyncState.synced,
          saved: false,
        ),
        l10n.discard_trail_confirm,
      );
    });
  });

  group('confirmDiscardTrail with onDiscard', () {
    Future<GoRouter> pumpDialog(WidgetTester tester) async {
      final router = GoRouter(
        initialLocation: '/create',
        routes: [
          GoRoute(path: '/create', builder: (_, _) => const Text('create')),
          GoRoute(path: '/library', builder: (_, _) => const Text('library')),
          GoRoute(
            path: '/edit',
            builder: (context, _) => TextButton(
              onPressed: () => confirmDiscardTrail(
                context,
                onDiscard: () => context.go('/library'),
              ),
              child: const Text('back'),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      );
      router.push('/edit');
      await tester.pumpAndSettle();
      await tester.tap(find.text('back'));
      await tester.pumpAndSettle();
      return router;
    }

    testWidgets('discarding goes there instead of one screen back', (
      tester,
    ) async {
      final router = await pumpDialog(tester);
      await tester.tap(find.text(l10n.discard));
      await tester.pumpAndSettle();

      expect(find.text('library'), findsOneWidget);
      expect(router.canPop(), isFalse);
    });

    testWidgets('cancelling stays', (tester) async {
      await pumpDialog(tester);
      await tester.tap(find.text(l10n.cancel));
      await tester.pumpAndSettle();

      expect(find.text('back'), findsOneWidget);
    });
  });
}
