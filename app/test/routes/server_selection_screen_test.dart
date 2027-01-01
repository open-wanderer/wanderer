import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/server_instance.dart';
import 'package:wanderer/provider/welcome/recent_servers_provider.dart';
import 'package:wanderer/provider/welcome/server_selection_provider.dart';
import 'package:wanderer/routes/server_selection_screen.dart';
import 'package:wanderer/util/recent_servers.dart';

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

  testWidgets('the prefilled URL does not filter the list, typing does', (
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
    expect(find.text('Wanderer'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'https://other.example');
    await tester.pumpAndSettle();
    expect(find.text('Wanderer'), findsNothing);
    expect(find.textContaining('No servers match'), findsOneWidget);
  });

  const closed = ServerInstance(
    name: 'Closed',
    url: 'https://closed.example',
    description: 'A small server',
    region: ['Germany'],
    language: ['German', 'English'],
    category: ['Biking', 'Hiking'],
    online: false,
    signupOpen: false,
    users: 1,
    publicTrails: 2373,
    demo: true,
  );

  testWidgets('a listed server shows its details and status', (tester) async {
    await tester.pumpWidget(_harness(null, available: const [closed]));
    await tester.pumpAndSettle();

    expect(find.text('A small server'), findsOneWidget);
    expect(find.text('For Germany · German, English'), findsOneWidget);
    expect(
      find.text('Mostly Biking, Hiking · 2,373 public trails · 1 user'),
      findsOneWidget,
    );
    expect(find.text('Offline'), findsOneWidget);
    expect(find.text('Signup closed'), findsOneWidget);
    expect(find.textContaining('For testing'), findsOneWidget);
    expect(find.text('Add your server'), findsOneWidget);
  });

  testWidgets('a server for the whole world is for everyone', (tester) async {
    await tester.pumpWidget(
      _harness(
        null,
        available: const [
          ServerInstance(
            url: 'https://open.example',
            region: ['World'],
            language: ['English'],
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('For everyone · English'), findsOneWidget);
  });

  testWidgets('a Last used server leaves out what may be outdated', (
    tester,
  ) async {
    await tester.pumpWidget(_harness(null, recent: const [closed]));
    await tester.pumpAndSettle();

    expect(find.text('Closed'), findsOneWidget);
    expect(find.text('Offline'), findsNothing);
    expect(find.text('Signup closed'), findsNothing);
    expect(find.textContaining('public trails'), findsNothing);
    expect(find.textContaining('For testing'), findsOneWidget);
  });

  test('a list entry without the newer fields still parses', () {
    final server = ServerInstance.fromJson({'url': 'https://old.example'});
    expect(server.signupOpen, isNull);
    expect(server.online, isNull);
    expect(server.demo, isFalse);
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
          available: const [
            ServerInstance(url: 'https://nameless.example'),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('nameless.example'), findsOneWidget);
    },
  );
}
