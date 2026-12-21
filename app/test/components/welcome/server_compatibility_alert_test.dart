import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/components/welcome/server_compatibility_alert.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/server_instance.dart';
import 'package:wanderer/provider/welcome/rejected_server_provider.dart';
import 'package:wanderer/provider/welcome/server_compatibility_provider.dart';
import 'package:wanderer/provider/welcome/server_selection_provider.dart';
import 'package:wanderer/util/server_compatibility.dart';

const _url = 'https://old.example';

/// Serves a selection without fetching wanderer.to/server/servers.json.
class _StubServerSelection extends ServerSelectionNotifier {
  @override
  Future<ServerState> build() async =>
      ServerState(const [], const ServerInstance(url: _url));
}

/// The real selection, which starts with the rejected server selected, over a
/// list that never loads.
class _SeededServerSelection extends ServerSelectionNotifier {
  @override
  Future<List<ServerInstance>> fetchServers() =>
      Completer<List<ServerInstance>>().future;
}

class _Rejected extends RejectedServer {
  _Rejected(this._initial);

  final RejectedServerState? _initial;

  @override
  RejectedServerState? build() => _initial;
}

const _signedOut = RejectedServerState(ServerInstance(url: _url), '0.21.2');

/// Shows the alert next to a probe of [selectedServerIncompatibleProvider],
/// the flag the welcome, login and register screens block their buttons on.
Widget _harness(
  ServerCompatibility compatibility, {
  RejectedServerState? rejected,
  Future<ServerCompatibility>? answer,
  bool seeded = false,
}) {
  return ProviderScope(
    overrides: [
      serverSelectionProvider.overrideWith(
        seeded ? _SeededServerSelection.new : _StubServerSelection.new,
      ),
      serverCompatibilityProvider(_url)
          .overrideWith((ref) => answer ?? Future.value(compatibility)),
      rejectedServerProvider.overrideWith(() => _Rejected(rejected)),
    ],
    child: MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      supportedLocales: const [Locale('en')],
      home: Scaffold(
        body: Column(
          children: [
            const ServerCompatibilityAlert(),
            Consumer(
              builder: (context, ref, _) => Text(
                'blocked: ${ref.watch(selectedServerIncompatibleProvider)}',
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('shows the alert and blocks sign-in on an incompatible server', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(const ServerCompatibility(false, '0.20.0')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Server not supported'), findsOneWidget);
    expect(find.text('Server version: 0.20.0'), findsOneWidget);
    expect(find.text('How to update the server'), findsOneWidget);
    expect(find.text('blocked: true'), findsOneWidget);
  });

  testWidgets('omits the version line when the server reports none', (
    tester,
  ) async {
    await tester.pumpWidget(_harness(const ServerCompatibility(false)));
    await tester.pumpAndSettle();

    expect(find.text('Server not supported'), findsOneWidget);
    expect(find.textContaining('Server version'), findsNothing);
  });

  testWidgets('stays hidden on a compatible server', (tester) async {
    await tester.pumpWidget(
      _harness(const ServerCompatibility(true, '0.22.0')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Server not supported'), findsNothing);
    expect(find.text('blocked: false'), findsOneWidget);
  });

  testWidgets('stays hidden and does not block when the check is undecided', (
    tester,
  ) async {
    await tester.pumpWidget(_harness(const ServerCompatibility(null)));
    await tester.pumpAndSettle();

    expect(find.text('Server not supported'), findsNothing);
    expect(find.text('blocked: false'), findsOneWidget);
  });

  testWidgets('the link to the update guide is at least 48 dp tall', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(const ServerCompatibility(false, '0.20.0')),
    );
    await tester.pumpAndSettle();

    final link = find.widgetWithText(TextButton, 'How to update the server');
    expect(tester.getSize(link).height, greaterThanOrEqualTo(48));
  });

  testWidgets('says nothing about a sign-out for a server picked by hand', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(const ServerCompatibility(false, '0.20.0')),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('You were signed out'), findsNothing);
  });

  group('for the server the user was signed out from', () {
    testWidgets('shows from the first frame, before any answer', (
      tester,
    ) async {
      final never = Completer<ServerCompatibility>();
      await tester.pumpWidget(
        _harness(
          const ServerCompatibility(null),
          rejected: _signedOut,
          answer: never.future,
          seeded: true,
        ),
      );

      expect(find.text('Server not supported'), findsOneWidget);
      expect(find.textContaining('You were signed out'), findsOneWidget);
      expect(find.text('Server version: 0.21.2'), findsOneWidget);
      expect(find.text('blocked: true'), findsOneWidget);
    });

    testWidgets('stays when the check cannot tell', (tester) async {
      await tester.pumpWidget(
        _harness(const ServerCompatibility(null), rejected: _signedOut),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('You were signed out'), findsOneWidget);
      expect(find.text('blocked: true'), findsOneWidget);
    });

    testWidgets('goes away when the check answers compatible', (tester) async {
      await tester.pumpWidget(
        _harness(
          const ServerCompatibility(true, '0.22.0'),
          rejected: _signedOut,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Server not supported'), findsNothing);
      expect(find.textContaining('You were signed out'), findsNothing);
      expect(find.text('blocked: false'), findsOneWidget);
    });

    testWidgets('puts the line between the body and the version', (
      tester,
    ) async {
      await tester.pumpWidget(
        _harness(
          const ServerCompatibility(false, '0.21.2'),
          rejected: _signedOut,
        ),
      );
      await tester.pumpAndSettle();

      double top(Finder finder) => tester.getTopLeft(finder).dy;
      final body = top(find.textContaining('runs a version of wanderer'));
      final line = top(find.textContaining('You were signed out'));
      final version = top(find.text('Server version: 0.21.2'));
      expect(line, greaterThan(body));
      expect(version, greaterThan(line));
    });
  });
}
