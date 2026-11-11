import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/settings.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/settings_provider.dart';
import 'package:wanderer/routes/settings_account_screen.dart';
import 'package:wanderer/util/image_cache.dart';
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

final _user = UserEntity(
  id: 'user-test-id',
  collectionId: 'users',
  collectionName: 'users',
  actorId: 'actor-id',
  username: 'tester',
  preferredUsername: 'tester',
  email: 'tester@example.invalid',
  iri: 'https://notice.example.invalid/u/tester',
  serverUrl: 'https://notice.example.invalid',
  created: DateTime(2024),
  updated: DateTime(2024),
  avatar: 'fixture.png',
);

/// Stub Auth notifier that returns a fixture [UserEntity] synchronously so
/// the screen renders without touching ObjectBox or the network.
class _StubAuth extends Auth {
  final logoutRequests = <bool>[];

  @override
  UserEntity build() => _user;

  @override
  Future<void> logout({bool purgePhotoJobs = false}) async {
    logoutRequests.add(purgePhotoJobs);
  }
}

// The screen includes a bio editor. Leave its unrelated WebView startup
// pending so the widget test can exercise the dialog without a native engine.
class _IdleWebViewPlatform extends WebViewPlatform {
  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => _IdleWebViewController(params);
}

class _IdleWebViewController extends PlatformWebViewController {
  _IdleWebViewController(super.params) : super.implementation();

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) =>
      Completer<void>().future;
}

void main() {
  for (final (language, qualifier) in [
    ('en', 'On servers with the new photo management system,'),
    ('de', 'Auf Servern mit der neuen Fotoverwaltung'),
    ('fr', 'On servers with the new photo management system,'),
  ]) {
    testWidgets('account deletion shows both warnings ($language)', (
      tester,
    ) async {
      final previousWebView = WebViewPlatform.instance;
      WebViewPlatform.instance = _IdleWebViewPlatform();
      addTearDown(() {
        if (previousWebView != null) WebViewPlatform.instance = previousWebView;
      });

      // Avoid a filesystem cache lookup or a network request for the avatar.
      final avatar = wandererImageProvider(
        _user.getFileUrl(_user.serverUrl, _user.avatar)!,
      );
      final imageCache = PaintingBinding.instance.imageCache;
      imageCache.putIfAbsent(
        avatar,
        () => OneFrameImageStreamCompleter(Completer<ImageInfo>().future),
      );
      addTearDown(() => imageCache.evict(avatar));

      final auth = _StubAuth();
      final requests = <RequestOptions>[];
      final api = Dio(BaseOptions(baseUrl: '${_user.serverUrl}/api/v1'));
      addTearDown(api.close);
      api.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requests.add(request);
            handler.resolve(
              Response<void>(requestOptions: request, statusCode: 204),
            );
          },
        ),
      );

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 480);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(() => auth),
            settingsProvider.overrideWithValue(const Settings(id: '1')),
            apiProvider.overrideWithValue(api),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: Locale(language),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(1.6)),
              child: child!,
            ),
            home: const SettingsAccountScreen(),
          ),
        ),
      );
      await tester.pump();

      // Pump the dialog transition without waiting for the stubbed editor.
      Future<void> tapAndAnimate(Finder finder) async {
        await tester.tap(finder.hitTestable());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

      final l10n = AppLocalizations.of(
        tester.element(find.byType(SettingsAccountScreen)),
      )!;
      final tile = find.widgetWithText(ListTile, l10n.delete_account);
      await tester.scrollUntilVisible(tile, 200);
      await tapAndAnimate(tile);

      final dialog = find.byType(AlertDialog);
      expect(dialog, findsOneWidget);
      expect(
        find.descendant(
          of: dialog,
          matching: find.text(l10n.account_delete_confirm),
        ),
        findsOneWidget,
      );
      final notice = find.descendant(
        of: dialog,
        matching: find.text(l10n.account_delete_photo_handover),
      );
      expect(l10n.account_delete_photo_handover, startsWith(qualifier));
      expect(notice, findsOneWidget);
      expect(
        Scrollable.of(tester.element(notice)).position.maxScrollExtent,
        greaterThan(0),
      );
      expect(requests, isEmpty);

      final cancel = find.widgetWithText(TextButton, l10n.cancel);
      await tapAndAnimate(cancel);
      expect(dialog, findsNothing);
      expect(requests, isEmpty);
      expect(auth.logoutRequests, isEmpty);

      await tapAndAnimate(tile);
      final confirm = find.widgetWithText(TextButton, l10n.delete_account);
      await tapAndAnimate(confirm);
      expect(dialog, findsNothing);
      expect(requests.map((request) => (request.method, request.path)), [
        ('DELETE', '/user/${_user.id}'),
      ]);
      expect(auth.logoutRequests, [true]);
    });
  }

  // Skipped: the bio section now uses WandererRichTextEditor, which
  // constructs a webview_flutter WebViewController synchronously in
  // initState. No WebViewPlatform is registered in the widget-test
  // environment, so the widget throws before rendering. Needs a fake
  // WebViewPlatform test double to re-enable.
  testWidgets(
    'account screen renders all five sections in fixed order',
    skip: true,
    (tester) async {
      // The screen may carry long content; give the test a tall viewport so
      // the lazily-built ListView mounts all rows at once.
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(_StubAuth.new),
            settingsProvider.overrideWithValue(
              const Settings(id: '1', bio: 'hello'),
            ),
          ],
          child: const MaterialApp(
            localizationsDelegates: [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            locale: Locale('en'),
            home: SettingsAccountScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // AppBar title.
      expect(find.text('Account'), findsOneWidget);

      // Bio section header — also appears as TextField hint text.
      expect(find.text('Add Bio'), findsWidgets);

      // Bio text field.
      expect(find.byType(TextField), findsWidgets);

      // Change email and Change password list tiles.
      expect(find.text('Change email'), findsOneWidget);
      expect(find.text('Change password'), findsOneWidget);

      // Delete account tile — last row.
      expect(find.text('Delete Account'), findsWidgets);

      // TODO: tap-to-save assertions require apiProvider/HTTP override fixtures
      // that the current test harness does not provide. The network paths are
      // covered by acceptance criteria and integration testing.
    },
  );
}
