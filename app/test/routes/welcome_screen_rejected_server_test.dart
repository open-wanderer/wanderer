import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/components/base/wanderer_button.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/i18n/app_localizations_en.dart';
import 'package:wanderer/models/oauth_provider.dart';
import 'package:wanderer/models/server_instance.dart';
import 'package:wanderer/provider/auth_methods_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/router_provider.dart' as app_router;
import 'package:wanderer/provider/welcome/rejected_server_provider.dart';
import 'package:wanderer/provider/welcome/server_compatibility_provider.dart';
import 'package:wanderer/provider/welcome/server_selection_provider.dart';
import 'package:wanderer/routes/welcome_screen.dart';
import 'package:wanderer/util/server_compatibility.dart';

const _oldUrl = 'https://old.example';
const _otherUrl = 'https://other.example';
const _old = ServerInstance(name: 'Old', url: _oldUrl);

final _l10n = AppLocalizationsEn();

class _SignedOut extends Auth {
  @override
  FutureOr<UserEntity?> build() => null;
}

/// The list of public servers never answers, which is the state of a device
/// without a connection.
class _OfflineServerSelection extends ServerSelectionNotifier {
  @override
  Future<List<ServerInstance>> fetchServers() =>
      Completer<List<ServerInstance>>().future;
}

class _StubRouter extends app_router.Router {
  _StubRouter(this._router);

  final GoRouter _router;

  @override
  GoRouter build() => _router;
}

typedef _Answer = Future<ServerCompatibility> Function();

const _oauth = OAuthProvider(
  name: 'oidc',
  displayName: 'Fake IdP',
  state: 'state',
  codeVerifier: 'verifier',
  url: 'https://idp.example/authorize',
);

class _Screen {
  _Screen(this.container);

  final ProviderContainer container;

  WandererButton button(String label) =>
      find.widgetWithText(WandererButton, label).evaluate().single.widget
          as WandererButton;

  bool get loginDisabled => button(_l10n.login).disabled;
  bool get registerDisabled => button(_l10n.register).disabled;
}

/// Pumps the welcome screen once, without settling.
Future<_Screen> _pump(
  WidgetTester tester, {
  ServerInstance? rejected,
  String? rejectedVersion,
  ServerInstance? selected,
  Map<String, _Answer> answers = const {},
  Size size = const Size(400, 800),
  double textScale = 1.0,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);

  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => const WelcomeScreen()),
      GoRoute(path: '/login', builder: (_, _) => const SizedBox()),
      GoRoute(path: '/register', builder: (_, _) => const SizedBox()),
      GoRoute(path: '/select-server', builder: (_, _) => const SizedBox()),
    ],
  );
  addTearDown(router.dispose);

  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      authProvider.overrideWith(_SignedOut.new),
      app_router.routerProvider.overrideWith(() => _StubRouter(router)),
      serverSelectionProvider.overrideWith(_OfflineServerSelection.new),
      for (final entry in answers.entries)
        serverCompatibilityProvider(entry.key)
            .overrideWith((ref) => entry.value()),
      authMethodsProvider(_oldUrl).overrideWith(
        (ref) async =>
            const AuthMethods(oauthProviders: [_oauth], signupDisabled: false),
      ),
      authMethodsProvider(_otherUrl).overrideWith(
        (ref) async =>
            const AuthMethods(oauthProviders: [_oauth], signupDisabled: false),
      ),
    ],
  );
  addTearDown(container.dispose);

  if (rejected != null) {
    container
        .read(rejectedServerProvider.notifier)
        .set(rejected, version: rejectedVersion);
  }
  if (selected != null) {
    container
        .read(serverSelectionProvider.notifier)
        .setSelectedServer(selected);
  }

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: const [Locale('en')],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
      ),
    ),
  );
  return _Screen(container);
}

/// The background animates for as long as the screen is up, so the tree never
/// settles; a few short frames let the providers answer.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  testWidgets('explains the sign-out in the first frame', (tester) async {
    final never = Completer<ServerCompatibility>();
    final screen = await _pump(
      tester,
      rejected: _old,
      rejectedVersion: '0.21.2',
      answers: {_oldUrl: () => never.future},
    );

    expect(find.text(_l10n.server_incompatible_title), findsOneWidget);
    expect(find.text(_l10n.server_incompatible), findsOneWidget);
    expect(find.text(_l10n.server_incompatible_signed_out), findsOneWidget);
    expect(
      find.text(_l10n.server_incompatible_version('0.21.2')),
      findsOneWidget,
    );
    expect(screen.loginDisabled, isTrue);
    expect(screen.registerDisabled, isTrue);
    expect(find.text('Fake IdP'), findsNothing);
  });

  testWidgets('stays while the check runs and when it cannot tell', (
    tester,
  ) async {
    final screen = await _pump(
      tester,
      rejected: _old,
      rejectedVersion: '0.21.2',
      answers: {_oldUrl: () async => const ServerCompatibility(null)},
    );
    await _settle(tester);

    expect(find.text(_l10n.server_incompatible_signed_out), findsOneWidget);
    expect(screen.loginDisabled, isTrue);
    expect(find.text('Fake IdP'), findsNothing);
  });

  testWidgets('goes away when the check answers compatible', (tester) async {
    final answer = Completer<ServerCompatibility>();
    final screen = await _pump(
      tester,
      rejected: _old,
      rejectedVersion: '0.21.2',
      answers: {_oldUrl: () => answer.future},
    );
    expect(find.text(_l10n.server_incompatible_signed_out), findsOneWidget);

    answer.complete(const ServerCompatibility(true, '0.22.0'));
    await _settle(tester);

    expect(find.text(_l10n.server_incompatible_title), findsNothing);
    expect(find.text(_l10n.server_incompatible_signed_out), findsNothing);
    expect(screen.loginDisabled, isFalse);
    expect(screen.registerDisabled, isFalse);
    expect(find.text('Fake IdP'), findsOneWidget);
  });

  testWidgets('prefers the version of the fresh answer', (tester) async {
    await _pump(
      tester,
      rejected: _old,
      rejectedVersion: '0.21.2',
      answers: {
        _oldUrl: () async => const ServerCompatibility(false, '0.21.9'),
      },
    );
    await _settle(tester);

    expect(
      find.text(_l10n.server_incompatible_version('0.21.9')),
      findsOneWidget,
    );
    expect(
      find.text(_l10n.server_incompatible_version('0.21.2')),
      findsNothing,
    );
  });

  testWidgets('is gone once another server is selected', (tester) async {
    final screen = await _pump(
      tester,
      rejected: _old,
      rejectedVersion: '0.21.2',
      answers: {
        _oldUrl: () async => const ServerCompatibility(null),
        _otherUrl: () async => const ServerCompatibility(true, '0.22.0'),
      },
    );
    expect(find.text(_l10n.server_incompatible_signed_out), findsOneWidget);

    screen.container
        .read(serverSelectionProvider.notifier)
        .setSelectedServer(const ServerInstance(url: _otherUrl));
    await _settle(tester);

    expect(find.text(_l10n.server_incompatible_title), findsNothing);
    expect(find.text(_l10n.server_incompatible_signed_out), findsNothing);
    expect(screen.loginDisabled, isFalse);
  });

  testWidgets(
    'a server that is too old and was picked by hand has no extra line',
    (tester) async {
      final screen = await _pump(
        tester,
        selected: const ServerInstance(url: _oldUrl),
        answers: {
          _oldUrl: () async => const ServerCompatibility(false, '0.21.2'),
        },
      );
      await _settle(tester);

      expect(find.text(_l10n.server_incompatible_title), findsOneWidget);
      expect(find.text(_l10n.server_incompatible_signed_out), findsNothing);
      expect(screen.loginDisabled, isTrue);
    },
  );

  testWidgets(
    'does not block a server that cannot be told apart and was not rejected',
    (tester) async {
      final screen = await _pump(
        tester,
        selected: const ServerInstance(url: _oldUrl),
        answers: {_oldUrl: () async => const ServerCompatibility(null)},
      );
      await _settle(tester);

      expect(find.text(_l10n.server_incompatible_title), findsNothing);
      expect(screen.loginDisabled, isFalse);
    },
  );

  group('layout', () {
    testWidgets('scrolls at the smallest size and the largest text', (
      tester,
    ) async {
      final never = Completer<ServerCompatibility>();
      await _pump(
        tester,
        rejected: _old,
        rejectedVersion: '0.21.2',
        answers: {_oldUrl: () => never.future},
        size: const Size(320, 568),
        textScale: 2.0,
      );
      await _settle(tester);
      expect(tester.takeException(), isNull);

      final register = find.widgetWithText(WandererButton, _l10n.register);
      await tester.ensureVisible(register);
      await _settle(tester);

      expect(tester.takeException(), isNull);
      final bottom = tester.getBottomLeft(register).dy;
      expect(bottom, lessThanOrEqualTo(568));
      expect(tester.getTopLeft(register).dy, greaterThanOrEqualTo(0));
    });

    testWidgets('keeps every control where it sits on a screen that fits it', (
      tester,
    ) async {
      await _pump(
        tester,
        selected: const ServerInstance(url: _otherUrl),
        answers: {_otherUrl: () async => const ServerCompatibility(true)},
      );
      await _settle(tester);

      double top(Finder finder) => tester.getTopLeft(finder.first).dy;

      expect(top(find.byType(SvgPicture)), 64);
      expect(top(find.byType(ListTile)), 424);
      expect(top(find.widgetWithText(WandererButton, _l10n.login)), 524);
      expect(top(find.widgetWithText(WandererButton, _l10n.register)), 588);
      expect(top(find.text('Fake IdP')), 720);
    });
  });
}
