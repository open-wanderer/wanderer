import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/server_instance.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_methods_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/provider/welcome/server_compatibility_provider.dart';
import 'package:wanderer/provider/welcome/server_selection_provider.dart';
import 'package:wanderer/routes/forgot_password_screen.dart';
import 'package:wanderer/routes/login_screen.dart';

class _Adapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  int status = 200;
  Completer<void>? hold;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    await hold?.future;
    return ResponseBody.fromString(
      'true',
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _StubApi extends Api {
  _StubApi(this._dio);
  final Dio _dio;

  @override
  Dio build() => _dio;
}

class _SignedOut extends Auth {
  @override
  Future<UserEntity?> build() async => null;
}

const _server = 'https://trails.example.org';

class _Selection extends ServerSelectionNotifier {
  @override
  Future<ServerState> build() async =>
      ServerState(const [], const ServerInstance(name: 'Trails', url: _server));
}

void main() {
  late _Adapter server;
  late ProviderContainer container;

  setUp(() => server = _Adapter());

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpLogin(
    WidgetTester tester, {
    bool passwordEnabled = true,
  }) async {
    tester.view.physicalSize = const Size(420, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dio = Dio(BaseOptions(baseUrl: '$_server/api/v1'))
      ..httpClientAdapter = server;
    container = ProviderContainer(
      overrides: [
        apiProvider.overrideWith(() => _StubApi(dio)),
        authProvider.overrideWith(_SignedOut.new),
        serverSelectionProvider.overrideWith(_Selection.new),
        selectedServerIncompatibleProvider.overrideWithValue(false),
        authMethodsProvider(_server).overrideWith(
          (ref) async => AuthMethods(
            oauthProviders: const [],
            signupDisabled: false,
            passwordEnabled: passwordEnabled,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    final router = GoRouter(
      initialLocation: '/welcome/login',
      routes: [
        GoRoute(
          path: '/welcome',
          builder: (_, _) => const SizedBox(),
          routes: [GoRoute(path: 'login', builder: (_, _) => LoginScreen())],
        ),
        GoRoute(
          path: '/forgot-password',
          builder: (_, state) =>
              ForgotPasswordScreen(initialEmail: state.extra as String?),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> openReset(WidgetTester tester, {String login = ''}) async {
    await pumpLogin(tester);
    if (login.isNotEmpty) {
      await tester.enterText(find.byType(TextField).first, login);
    }
    await tester.tap(find.text('Forgot your password?'));
    await settle(tester);
    expect(find.byType(ForgotPasswordScreen), findsOneWidget);
  }

  final send = find.text('Send link');
  String input(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  testWidgets('takes over the email address and confirms the request', (
    tester,
  ) async {
    await openReset(tester, login: 'anna@example.org');
    expect(input(tester), 'anna@example.org');
    expect(find.text('trails.example.org'), findsOneWidget);

    server.hold = Completer();
    await tester.tap(send);
    await settle(tester);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    server.hold!.complete();
    await settle(tester);

    expect(server.requests.single.path, '/auth/reset');
    expect(server.requests.single.data, {'email': 'anna@example.org'});
    expect(find.text('Check your inbox'), findsOneWidget);
    expect(
      find.textContaining('an account for anna@example.org on trails.example'),
      findsOneWidget,
    );

    await tester.tap(find.text('Back to login'));
    await settle(tester);
    expect(find.byType(ForgotPasswordScreen), findsNothing);
    expect(find.byType(LoginScreen), findsOneWidget);
  });

  testWidgets('a username is not taken over', (tester) async {
    await openReset(tester, login: 'anna');
    expect(input(tester), isEmpty);
  });

  testWidgets('something that is no email address is not sent', (tester) async {
    await openReset(tester);
    await tester.tap(send);
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'anna');
    await tester.tap(send);
    await settle(tester);
    expect(server.requests, isEmpty);

    await tester.enterText(find.byType(TextField), ' anna@example.org ');
    await tester.tap(send);
    await settle(tester);
    expect(server.requests.single.data, {'email': 'anna@example.org'});
  });

  testWidgets('another address can be used afterwards', (tester) async {
    await openReset(tester, login: 'anna@example.org');
    await tester.tap(send);
    await settle(tester);
    await tester.tap(find.text('Use another address'));
    await settle(tester);
    expect(input(tester), 'anna@example.org');
    expect(send, findsOneWidget);
  });

  testWidgets('an error keeps the form as it is', (tester) async {
    server.status = 500;
    await openReset(tester, login: 'anna@example.org');
    await tester.tap(send);
    await settle(tester);
    expect(container.read(toastProvider).single.type, ToastType.error);
    expect(find.text('Check your inbox'), findsNothing);
    expect(input(tester), 'anna@example.org');
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('is not offered where password login is off', (tester) async {
    await pumpLogin(tester, passwordEnabled: false);
    expect(find.text('Forgot your password?'), findsNothing);
  });
}
