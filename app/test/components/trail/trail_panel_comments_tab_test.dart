import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/components/trail/comment_list.dart';
import 'package:wanderer/components/trail/trail_panel.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/trail/trail_sync_provider.dart';

class _SignedOut extends Auth {
  @override
  UserEntity? build() => null;
}

class _Offline extends OnlineStatus {
  @override
  bool build() => false;
}

class _NoSync extends TrailSync {
  @override
  Set<String> build() => const {};
}

void main() {
  Future<void> pump(WidgetTester tester, Trail trail) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          authProvider.overrideWith(_SignedOut.new),
          unitProvider.overrideWithValue('metric'),
          onlineStatusProvider.overrideWith(_Offline.new),
          trailSyncProvider.overrideWith(_NoSync.new),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: TrailPanel(
              trail: trail,
              scrollController: controller,
              showComments: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  final trail = Trail.empty().copyWith(
    id: 't',
    expand: null,
    photos: const [],
    localPhotos: const [],
    description: '',
    category: null,
    syncState: TrailSyncState.synced,
  );

  testWidgets('opens on the content of the comments tab', (tester) async {
    await pump(tester, trail);
    expect(find.byType(CommentList), findsOneWidget);
    expect(find.text('Description'), findsNothing);
  });

  testWidgets('falls back to the description without that tab', (tester) async {
    await pump(tester, trail.copyWith(syncState: TrailSyncState.pending));
    expect(find.byType(CommentList), findsNothing);
    expect(find.text('Description'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
