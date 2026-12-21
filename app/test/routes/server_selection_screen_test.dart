import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:dio/dio.dart';
import 'package:wanderer/models/server_instance.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/welcome/recent_servers_provider.dart';
import 'package:wanderer/provider/welcome/server_compatibility_provider.dart';
import 'package:wanderer/provider/welcome/server_selection_provider.dart';
import 'package:wanderer/routes/server_selection_screen.dart';
import 'package:wanderer/util/recent_servers.dart';
import 'package:wanderer/util/server_compatibility.dart';

/// Serves a selection without touching the network — the real notifier fetches
/// wanderer.to/server/servers.json in `build()`. An empty instance list keeps
/// the list body free of `CachedNetworkImageProvider` rows.
class _StubServerSelection extends ServerSelectionNotifier {
  _StubServerSelection(this.selected, this.available);

  final ServerInstance? selected;
  final List<ServerInstance> available;

  @override
  Future<ServerState> build() async => ServerState(available, selected);
}

/// A servers.json fetch that never settles — used to prove the "Last used"
/// section renders alongside the loading spinner, not only once data arrives.
class _PendingServerSelection extends ServerSelectionNotifier {
  @override
  Future<ServerState> build() {
    return Completer<ServerState>().future;
  }
}

/// Keeps the recent list in memory instead of ObjectBox, so the remove button
/// can be exercised end to end.
class _StubRecentServers extends RecentServersNotifier {
  _StubRecentServers(this.initial);

  final List<ServerInstance> initial;

  @override
  List<ServerInstance> build() => initial;

  @override
  void remove(ServerInstance server) {
    state = removeRecentServer(state, server);
  }
}

class _StubApi extends Api {
  @override
  Dio build() => Dio();
}

Widget _harness(
  ServerInstance? selected, {
  List<ServerInstance> available = const [],
  List<ServerInstance> recent = const [],
  ServerSelectionNotifier Function()? serverSelectionOverride,
}) {
  return ProviderScope(
    overrides: [
      serverSelectionProvider.overrideWith(
        serverSelectionOverride ??
            () => _StubServerSelection(selected, available),
      ),
      recentServersProvider.overrideWith(() => _StubRecentServers(recent)),
    ],
    child: const MaterialApp(
      localizationsDelegates: [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      supportedLocales: [Locale('en')],
      home: ServerSelectionScreen(),
    ),
  );
}

void main() {
  testWidgets(
    'prefills the field with the instance already selected, port included',
    (tester) async {
      await tester.pumpWidget(
        _harness(const ServerInstance(url: 'https://example.com:8443')),
      );
      await tester.pumpAndSettle();

      expect(find.text('https://example.com:8443'), findsOneWidget);
    },
  );

  testWidgets('leaves the field empty when no instance is selected', (
    tester,
  ) async {
    await tester.pumpWidget(_harness(null));
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, isEmpty);
  });

  testWidgets('the prefill seeds the list filter as well as the field', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(
        const ServerInstance(url: 'https://self.hosted.example'),
        available: const [
          ServerInstance(name: 'Wanderer', url: 'https://wanderer.to'),
        ],
      ),
    );
    await tester.pumpAndSettle();

    // The "no servers match" branch is gated on a non-empty search query, so
    // reaching it proves the prefilled URL was applied as the filter — and it
    // is the branch offering the custom-URL button.
    expect(find.textContaining('No servers match'), findsOneWidget);
  });

  testWidgets('with no recorded servers, no Last used text is rendered', (
    tester,
  ) async {
    await tester.pumpWidget(_harness(null));
    await tester.pumpAndSettle();

    expect(find.text('Last used'), findsNothing);
    expect(find.text('Community instances'), findsNothing);
  });

  testWidgets(
    'renders a Last used header and tiles for recorded servers, nameless-safe',
    (tester) async {
      await tester.pumpWidget(
        _harness(
          null,
          recent: const [
            ServerInstance(url: 'https://self.hosted.example'),
            ServerInstance(name: 'Wanderer', url: 'https://wanderer.to'),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Last used'), findsOneWidget);
      expect(find.text('Community instances'), findsOneWidget);
      expect(find.text('self.hosted.example'), findsOneWidget);
      expect(find.text('Wanderer'), findsOneWidget);
    },
  );

  testWidgets('the X button removes a Last used entry, and only there', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(
        null,
        available: const [ServerInstance(url: 'https://remote.example')],
        recent: const [
          ServerInstance(url: 'https://self.hosted.example'),
          ServerInstance(url: 'https://other.example'),
        ],
      ),
    );
    await tester.pumpAndSettle();

    // One per Last used tile; the remote list gets none.
    expect(find.byTooltip('Remove'), findsNWidgets(2));

    await tester.tap(find.byTooltip('Remove').first);
    await tester.pumpAndSettle();

    expect(find.text('self.hosted.example'), findsNothing);
    expect(find.text('other.example'), findsOneWidget);

    await tester.tap(find.byTooltip('Remove'));
    await tester.pumpAndSettle();

    expect(find.text('Last used'), findsNothing);
    expect(find.byTooltip('Remove'), findsNothing);
  });

  testWidgets(
    'Last used renders alongside the spinner while servers.json is loading',
    (tester) async {
      await tester.pumpWidget(
        _harness(
          null,
          recent: const [ServerInstance(url: 'https://self.hosted.example')],
          serverSelectionOverride: _PendingServerSelection.new,
        ),
      );
      // The stub notifier never completes, so pumpAndSettle would hang.
      await tester.pump();

      expect(find.text('Last used'), findsOneWidget);
      expect(find.text('self.hosted.example'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    },
  );

  testWidgets(
    'a nameless entry in the remote list renders without a null-bang crash',
    (tester) async {
      await tester.pumpWidget(
        _harness(
          null,
          available: const [ServerInstance(url: 'https://nameless.example')],
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('nameless.example'), findsOneWidget);
    },
  );

  testWidgets('choosing a server asks it for its version again', (
    tester,
  ) async {
    const old = ServerInstance(name: 'Old', url: 'https://old.example');
    var asked = 0;
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, _) => Consumer(
            builder: (context, ref, _) {
              ref.watch(serverCompatibilityProvider(old.url));
              return TextButton(
                onPressed: () => context.push('/select'),
                child: const Text('open'),
              );
            },
          ),
        ),
        GoRoute(
          path: '/select',
          builder: (context, _) => const ServerSelectionScreen(),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          serverSelectionProvider.overrideWith(
            () => _StubServerSelection(old, const []),
          ),
          recentServersProvider.overrideWith(
            () => _StubRecentServers(const [old]),
          ),
          apiProvider.overrideWith(_StubApi.new),
          serverCompatibilityProvider(old.url).overrideWith((ref) async {
            asked++;
            return const ServerCompatibility(false, '0.21.2');
          }),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: const [Locale('en')],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(asked, 1);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Old'));
    await tester.pumpAndSettle();

    expect(asked, 2);
  });
}
