// Mounts the real report screen on a router with a page below it. The HTTP
// adapter, the signed-in user and the online state are the only replacements.

import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/models/report.dart';
import 'package:wanderer/models/summit_log.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/components/moderation/report_image_field.dart';
import 'package:wanderer/routes/report_screen.dart';
import 'package:wanderer/theme/colors.dart';
import 'package:wanderer/theme/theme.dart';

import '../provider/moderation/moderation_test_server.dart';
import '../real_text.dart';

UserEntity _user(String id) => UserEntity(
  id: id,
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

class _StubAuth extends Auth {
  @override
  Future<UserEntity?> build() async => _user('user-me');
}

class _SwitchableAuth extends Auth {
  @override
  Future<UserEntity?> build() async => _user('user-me');

  void switchTo(String id) => state = AsyncData(_user(id));
}

class _StubApi extends Api {
  _StubApi(this._dio);

  final Dio _dio;

  @override
  Dio build() => _dio;
}

class _Offline extends OnlineStatus {
  @override
  bool build() => false;
}

const _bob = TestActor(
  id: 'actor-bob',
  preferredUsername: 'bob',
  username: 'Bob Remote',
  domain: 'other.example',
);
const _local = TestActor(
  id: 'actor-local',
  preferredUsername: 'lena',
  username: 'Lena',
);
const _sameServer = TestActor(
  id: 'actor-same',
  preferredUsername: 'sam',
  username: 'Sam',
  domain: 'example.test',
);

SummitLog _log() => SummitLog(
  id: 'log000000000001',
  date: '2026-12-03',
  collectionId: 'summit_logs',
  collectionName: 'summit_logs',
  created: DateTime(2026, 12, 3),
  updated: DateTime(2026, 12, 3),
  expand: SummitLogExpand(author: Actor.fromJson(_bob.toJson())),
);

ReportTarget _trailBy(
  TestActor actor, {
  String id = 'trail0000000001',
  String name = 'Ridge walk',
}) {
  final trail = Trail.empty().copyWith(
    id: id,
    name: name,
    author: actor.id,
    expand: TrailExpand(author: Actor.fromJson(actor.toJson())),
  );
  return ReportTarget.trail(trail)!;
}

const _commentError = 'Write a comment so the admins know what is wrong.';
const _lead = 'The admins of this server will review your report.';

void main() {
  late ModerationTestServer server;
  late List<String> announcements;

  setUp(() {
    server = ModerationTestServer();
    announcements = [];
  });

  Future<ProviderContainer> pumpReport(
    WidgetTester tester, {
    ReportTarget? target,
    Size size = const Size(800, 1600),
    double textScale = 1.0,
    double keyboard = 0,
    ThemeData? theme,
    bool online = true,
    bool switchableAuth = false,
    ReportImagePicker? imagePicker,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(
      SystemChannels.accessibility,
      (message) async {
        final map = message as Map;
        if (map['type'] == 'announce') {
          announcements.add((map['data'] as Map)['message'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<dynamic>(
            SystemChannels.accessibility,
            null,
          ),
    );

    final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
      ..httpClientAdapter = server;
    final reportTarget = target ?? _trailBy(_bob);
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const Scaffold(body: Text('below')),
        ),
        GoRoute(
          path: '/report',
          builder: (context, state) => ReportScreen(
            target: state.extra as ReportTarget,
            imagePicker: imagePicker ?? (_) async => null,
          ),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiProvider.overrideWith(() => _StubApi(dio)),
          if (switchableAuth)
            authProvider.overrideWith(_SwitchableAuth.new)
          else
            authProvider.overrideWith(_StubAuth.new),
          if (!online) onlineStatusProvider.overrideWith(_Offline.new),
        ],
        child: MaterialApp.router(
          theme: theme,
          routerConfig: router,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold)),
    );
    await container.read(authProvider.future);
    unawaited(router.push('/report', extra: reportTarget));
    await tester.pumpAndSettle();
    return container;
  }

  Finder categoryRow(String label) =>
      find.widgetWithText(RadioListTile<ReportCategory>, label);

  Future<void> reveal(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      80,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
  }

  Future<void> choose(WidgetTester tester, String label) async {
    await reveal(tester, categoryRow(label));
    await tester.tap(categoryRow(label));
    await tester.pump();
  }

  Future<void> typeComment(WidgetTester tester, String text) async {
    await reveal(tester, find.byType(TextField));
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
  }

  Future<void> send(WidgetTester tester) async {
    final button = find.text('Send report');
    await reveal(tester, button);
    await tester.tap(button);
    await tester.pump();
  }

  /// Whether the widget found by [finder] is the focused one, sits inside it
  /// or contains it.
  bool focused(WidgetTester tester, Finder finder) {
    final primary = FocusManager.instance.primaryFocus;
    final focusContext = primary?.context;
    if (primary == null || primary is FocusScopeNode || focusContext == null) {
      return false;
    }
    final element = tester.element(finder);
    bool isAncestor(Element ancestor, Element of) {
      var found = ancestor == of;
      of.visitAncestorElements((e) {
        if (e == ancestor) found = true;
        return !found;
      });
      return found;
    }

    return isAncestor(focusContext as Element, element) ||
        isAncestor(element, focusContext);
  }

  List<LoggedRequest> puts() => server.requestsOf('PUT', '/report/form');

  Map<String, String> fieldsOf(LoggedRequest request) => {
    for (final f in (request.body as FormData).fields) f.key: f.value,
  };

  Finder inFooter(Finder f) => find.descendant(
    of: find.byKey(const ValueKey('report footer')),
    matching: f,
  );

  Finder inComment(Finder f) => find.descendant(
    of: find.byKey(const ValueKey('report comment')),
    matching: f,
  );

  const duplicate =
      'You already reported this in this category. If something else applies, '
      'choose a different category.';

  group('the form', () {
    testWidgets('opens for a trail with nothing chosen', (tester) async {
      await pumpReport(tester);

      expect(find.text('Report trail'), findsOneWidget);
      expect(find.text('Ridge walk'), findsOneWidget);
      expect(find.text('by @bob@other.example'), findsOneWidget);
      expect(find.text('What is wrong?'), findsOneWidget);
      for (final label in [
        'Spam',
        'Illegal content',
        'Harassment',
        'Sexual content',
        'Other',
      ]) {
        expect(categoryRow(label), findsOneWidget);
      }
      expect(
        find.text(
          'Ads, scams, or the same unwanted content posted again and again.',
        ),
        findsOneWidget,
      );
      expect(find.text('Explicit sexual images or text.'), findsOneWidget);
      expect(
        tester
            .widget<RadioGroup<ReportCategory>>(
              find.byType(RadioGroup<ReportCategory>),
            )
            .groupValue,
        isNull,
      );
      expect(
        find.text(
          'Your report goes to the admins of this server. The author is not told.',
        ),
        findsOneWidget,
      );
      expect(find.byType(CheckboxListTile), findsNothing);
      expect(
        tester.widget<ElevatedButton>(find.byType(ElevatedButton)).enabled,
        isTrue,
      );
      expect(puts(), isEmpty);
    });

    testWidgets('names the summit log by its date', (tester) async {
      final target = ReportTarget.summitLog(_log(), 'December 3, 2026')!;
      await pumpReport(tester, target: target);

      expect(find.text('Report summit log'), findsOneWidget);
      expect(find.text('Summit log on December 3, 2026'), findsOneWidget);
    });
  });

  group('validation', () {
    testWidgets('an empty form shows both lines and focuses the first row', (
      tester,
    ) async {
      await pumpReport(tester);

      await send(tester);

      expect(find.text('Choose what is wrong.'), findsOneWidget);
      expect(
        find.text('Write a comment so the admins know what is wrong.'),
        findsOneWidget,
      );
      expect(focused(tester, categoryRow('Spam')), isTrue);
      expect(puts(), isEmpty);
    });

    for (final (name, size, textScale) in const [
      ('a phone', Size(402, 874), 1.0),
      ('a phone at 200 percent', Size(402, 874), 2.0),
      ('a small phone at 200 percent', Size(320, 568), 2.0),
      ('a phone on its side', Size(874, 402), 1.0),
    ]) {
      testWidgets('an empty form shows the category line on $name', (
        tester,
      ) async {
        await pumpReport(tester, size: size, textScale: textScale);

        await send(tester);
        await tester.pumpAndSettle();

        final view = tester.getRect(find.byType(SingleChildScrollView).first);
        final line = tester.getRect(find.text('Choose what is wrong.'));
        expect(line.top, greaterThanOrEqualTo(view.top));
        expect(line.bottom, lessThanOrEqualTo(view.bottom));
        expect(focused(tester, categoryRow('Spam')), isTrue);
      });
    }

    testWidgets('a category alone leaves only the comment line and its focus', (
      tester,
    ) async {
      await pumpReport(tester);
      await choose(tester, 'Harassment');

      await send(tester);

      expect(find.text('Choose what is wrong.'), findsNothing);
      expect(
        find.text('Write a comment so the admins know what is wrong.'),
        findsOneWidget,
      );
      expect(focused(tester, find.byType(TextField)), isTrue);
      expect(
        tester
            .widget<RadioGroup<ReportCategory>>(
              find.byType(RadioGroup<ReportCategory>),
            )
            .groupValue,
        ReportCategory.harassment,
      );
      expect(puts(), isEmpty);
    });

    testWidgets('a comment alone leaves only the category line', (
      tester,
    ) async {
      await pumpReport(tester);
      await typeComment(tester, 'The photos are not mine.');

      await send(tester);

      expect(find.text('Choose what is wrong.'), findsOneWidget);
      expect(
        find.text('Write a comment so the admins know what is wrong.'),
        findsNothing,
      );
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'The photos are not mine.',
      );
    });

    testWidgets('spaces do not count as a comment', (tester) async {
      await pumpReport(tester);
      await choose(tester, 'Spam');
      await typeComment(tester, '   \n ');

      await send(tester);

      expect(
        find.text('Write a comment so the admins know what is wrong.'),
        findsOneWidget,
      );
      expect(puts(), isEmpty);
    });

    testWidgets('a line goes away when its field changes', (tester) async {
      await pumpReport(tester);
      await send(tester);

      await choose(tester, 'Spam');
      expect(find.text('Choose what is wrong.'), findsNothing);

      await typeComment(tester, 'x');
      expect(
        find.text('Write a comment so the admins know what is wrong.'),
        findsNothing,
      );
    });
  });

  group('sending', () {
    testWidgets('sends the chosen values and shows the sent stage', (
      tester,
    ) async {
      await pumpReport(tester);
      await choose(tester, 'Illegal content');
      await typeComment(tester, '  Sells knives.  ');

      await send(tester);
      await tester.pumpAndSettle();

      expect(puts(), hasLength(1));
      final fields = fieldsOf(puts().single);
      expect(fields['target_kind'], 'trail');
      expect(fields['target_id'], 'trail0000000001');
      expect(fields['category'], 'illegal');
      expect(fields['comment'], 'Sells knives.');
      expect(fields.containsKey('forward'), isFalse);

      expect(find.text('Report sent'), findsOneWidget);
      expect(find.text(_lead), findsOneWidget);
      expect(find.text('Send report'), findsNothing);
      expect(focused(tester, find.text(_lead)), isTrue);
      expect(announcements, ['Report sent. $_lead']);
    });

    testWidgets('Done closes the screen', (tester) async {
      await pumpReport(tester);
      await choose(tester, 'Spam');
      await typeComment(tester, 'Ads.');
      await send(tester);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      expect(find.text('below'), findsOneWidget);
      expect(find.text('Report sent'), findsNothing);
    });

    testWidgets('back closes the sent stage', (tester) async {
      await pumpReport(tester);
      await choose(tester, 'Spam');
      await typeComment(tester, 'Ads.');
      await send(tester);
      await tester.pumpAndSettle();

      await tester.tap(find.byType(BackButtonIcon));
      await tester.pumpAndSettle();

      expect(find.text('below'), findsOneWidget);
    });

    testWidgets(
      'disables every input while sending and ignores a second press',
      (tester) async {
        server.forwardHosts['trail|trail0000000001'] = 'other.example';
        await pumpReport(tester);
        await choose(tester, 'Spam');
        await typeComment(tester, 'Ads.');
        final handle = tester.ensureSemantics();
        final hold = server.hold('PUT', '/report/form');

        await send(tester);
        await tester.pump();

        expect(
          tester.widget<TextField>(find.byType(TextField)).enabled,
          isFalse,
        );
        for (final tile in tester.widgetList<RadioListTile<ReportCategory>>(
          find.byType(RadioListTile<ReportCategory>),
        )) {
          expect(tile.enabled, isFalse);
        }
        expect(
          tester
              .widget<CheckboxListTile>(find.byType(CheckboxListTile))
              .onChanged,
          isNull,
        );
        expect(find.bySemanticsLabel('Sending report'), findsOneWidget);

        await tester.tap(find.byType(ElevatedButton), warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 50));
        expect(puts(), hasLength(1));

        hold.complete();
        await tester.pumpAndSettle();
        expect(find.text('Report sent'), findsOneWidget);
        handle.dispose();
      },
    );

    testWidgets(
      'going back ends the request and its late answer changes nothing',
      (tester) async {
        await pumpReport(tester);
        await choose(tester, 'Spam');
        await typeComment(tester, 'Ads.');
        final hold = server.hold('PUT', '/report/form');
        await send(tester);
        await tester.pump();

        await tester.tap(find.byType(BackButtonIcon));
        await tester.pumpAndSettle();
        expect(find.text('below'), findsOneWidget);
        expect(server.cancelled, contains('PUT /report/form'));

        hold.complete();
        await tester.pumpAndSettle();
        expect(find.text('below'), findsOneWidget);
        expect(find.text('Report sent'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('offline keeps the input and sends nothing', (tester) async {
      final container = await pumpReport(tester, online: false);
      await choose(tester, 'Spam');
      await typeComment(tester, 'Ads.');

      await send(tester);

      expect(puts(), isEmpty);
      expect(
        [for (final t in container.read(toastProvider)) t.text],
        ["You're offline — try again once you're back online."],
      );
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Ads.',
      );
      expect(focused(tester, find.text('Send report')), isTrue);
    });

    testWidgets('sends nothing for another account', (tester) async {
      final container = await pumpReport(tester, switchableAuth: true);
      await choose(tester, 'Spam');
      await typeComment(tester, 'Ads.');
      (container.read(authProvider.notifier) as _SwitchableAuth).switchTo(
        'user-other',
      );
      await tester.pump();

      await send(tester);
      await tester.pumpAndSettle();

      expect(puts(), isEmpty);
      expect(find.text('below'), findsOneWidget);
    });
  });

  group('refusals', () {
    Map<String, dynamic> code(String field, String value) => {
      'status': 400,
      'data': {
        field: {'code': value},
      },
    };

    Future<void> fill(WidgetTester tester) async {
      await choose(tester, 'Harassment');
      await typeComment(tester, 'Insults in the comments.');
    }

    void expectInputKept(WidgetTester tester) {
      expect(
        tester
            .widget<RadioGroup<ReportCategory>>(
              find.byType(RadioGroup<ReportCategory>),
            )
            .groupValue,
        ReportCategory.harassment,
      );
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Insults in the comments.',
      );
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isTrue);
    }

    testWidgets('a duplicate is also the description of the group', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpReport(tester);
      await fill(tester);
      server.respondWith(
        'PUT',
        '/report/form',
        400,
        code('report', 'report_duplicate'),
      );

      await send(tester);
      await tester.pumpAndSettle();

      final group = find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == 'What is wrong?',
      );
      expect(tester.getSemantics(group).hint, duplicate);
      handle.dispose();
    });

    testWidgets('a duplicate stays in the footer and focuses the chosen row', (
      tester,
    ) async {
      await pumpReport(tester);
      await fill(tester);
      server.respondWith(
        'PUT',
        '/report/form',
        400,
        code('report', 'report_duplicate'),
      );

      await send(tester);
      await tester.pumpAndSettle();

      expect(inFooter(find.text(duplicate)), findsOneWidget);
      expect(focused(tester, categoryRow('Harassment')), isTrue);
      expectInputKept(tester);

      await choose(tester, 'Spam');
      expect(find.text(duplicate), findsNothing);
    });

    for (final entry in {
      'report_rate_limited': 'You sent too many reports. Try again later.',
      'target_unavailable':
          "This item is no longer available, so it can't be reported.",
      'own_content': "You can't report your own content.",
    }.entries) {
      testWidgets('${entry.key} shows its line in the footer', (tester) async {
        await pumpReport(tester);
        await fill(tester);
        server.respondWith(
          'PUT',
          '/report/form',
          400,
          code('report', entry.key),
        );

        await send(tester);
        await tester.pumpAndSettle();

        expect(inFooter(find.text(entry.value)), findsOneWidget);
        expect(focused(tester, find.text('Send report')), isTrue);
        expectInputKept(tester);
      });
    }

    testWidgets('a server error shows the generic line in the footer', (
      tester,
    ) async {
      await pumpReport(tester);
      await fill(tester);
      server.respondWith('PUT', '/report/form', 500);

      await send(tester);
      await tester.pumpAndSettle();

      expect(
        inFooter(find.text('Your report could not be sent. Please try again.')),
        findsOneWidget,
      );
      expectInputKept(tester);
    });

    testWidgets('a lost connection shows the generic line and a retry works', (
      tester,
    ) async {
      await pumpReport(tester);
      await fill(tester);
      server.respondWith('PUT', '/report/form', 502);
      await send(tester);
      await tester.pumpAndSettle();
      expect(
        inFooter(find.text('Your report could not be sent. Please try again.')),
        findsOneWidget,
      );

      server.clearOverrides();
      await send(tester);
      await tester.pumpAndSettle();

      expect(find.text('Report sent'), findsOneWidget);
      expect(puts(), hasLength(2));
    });

    testWidgets('a comment that is too long is named at the field', (
      tester,
    ) async {
      await pumpReport(tester);
      await fill(tester);
      server.respondWith(
        'PUT',
        '/report/form',
        400,
        code('comment', 'validation_max_text_constraint'),
      );

      await send(tester);
      await tester.pumpAndSettle();

      expect(
        inComment(
          find.text('The comment is too long. Use at most 1,000 characters.'),
        ),
        findsOneWidget,
      );
      expect(focused(tester, find.byType(TextField)), isTrue);
      expectInputKept(tester);
    });

    testWidgets('a comment the server finds empty is named at the field', (
      tester,
    ) async {
      await pumpReport(tester);
      await fill(tester);
      server.respondWith('PUT', '/report/form', 400, {
        'detail': [
          {
            'path': ['comment'],
            'code': 'too_small',
          },
        ],
      });

      await send(tester);
      await tester.pumpAndSettle();

      expect(
        inComment(
          find.text('Write a comment so the admins know what is wrong.'),
        ),
        findsOneWidget,
      );
    });
  });

  group('forwarding', () {
    testWidgets('is not offered while the host is unknown', (tester) async {
      await pumpReport(tester);

      expect(find.byType(CheckboxListTile), findsNothing);
      expect(server.requestsOf('GET', '/report/forward'), hasLength(1));
    });

    testWidgets('is not offered when the lookup fails', (tester) async {
      server.respondWith('GET', '/report/forward', 500);
      await pumpReport(tester);

      expect(find.byType(CheckboxListTile), findsNothing);
    });

    testWidgets('is offered unchecked with the host named twice', (
      tester,
    ) async {
      server.forwardHosts['trail|trail0000000001'] = 'other.example';
      await pumpReport(tester);

      final tile = tester.widget<CheckboxListTile>(
        find.byType(CheckboxListTile),
      );
      expect(tile.value, isFalse);
      expect(
        find.text('Also send this report to other.example'),
        findsOneWidget,
      );
      expect(
        find.text(
          'Your comment goes to the admins of other.example without your name.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('sends no forward part unless the box is ticked', (
      tester,
    ) async {
      server.forwardHosts['trail|trail0000000001'] = 'other.example';
      await pumpReport(tester);
      await choose(tester, 'Spam');
      await typeComment(tester, 'Ads.');

      await send(tester);
      await tester.pumpAndSettle();

      expect(fieldsOf(puts().single).containsKey('forward'), isFalse);
    });

    testWidgets('sends the forward part when the box is ticked', (
      tester,
    ) async {
      server.forwardHosts['trail|trail0000000001'] = 'other.example';
      await pumpReport(tester);
      await choose(tester, 'Spam');
      await typeComment(tester, 'Ads.');
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();

      await send(tester);
      await tester.pumpAndSettle();

      expect(fieldsOf(puts().single)['forward'], 'true');
    });

    testWidgets('keeps the choice after a refusal', (tester) async {
      server.forwardHosts['trail|trail0000000001'] = 'other.example';
      await pumpReport(tester);
      await choose(tester, 'Spam');
      await typeComment(tester, 'Ads.');
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      server.respondWith('PUT', '/report/form', 500);

      await send(tester);
      await tester.pumpAndSettle();

      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isTrue,
      );
    });

    testWidgets('asks nothing for an author on this server', (tester) async {
      await pumpReport(tester, target: _trailBy(_local));
      expect(server.requestsOf('GET', '/report/forward'), isEmpty);
    });

    testWidgets('asks nothing for an author whose domain is the server', (
      tester,
    ) async {
      await pumpReport(tester, target: _trailBy(_sameServer));
      expect(server.requestsOf('GET', '/report/forward'), isEmpty);
    });
  });

  group('the counter', () {
    String text(int length) => List.filled(length, 'a').join();

    testWidgets('shows from 100 characters left', (tester) async {
      await pumpReport(tester);

      await typeComment(tester, text(899));
      expect(find.textContaining('left'), findsNothing);

      await typeComment(tester, text(900));
      expect(find.text('100 characters left'), findsOneWidget);

      await typeComment(tester, text(999));
      expect(find.text('1 character left'), findsOneWidget);
    });

    testWidgets('is part of the description of the field', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpReport(tester);

      await typeComment(tester, text(950));

      expect(
        tester.getSemantics(find.byType(TextField)).hint,
        contains('50 characters left'),
      );
      handle.dispose();
    });

    testWidgets('turns to the error colour at the limit', (tester) async {
      await pumpReport(tester);

      await typeComment(tester, text(1000));

      final counter = tester.widget<Text>(find.text('0 characters left'));
      expect(counter.style?.color, AppColors.errorTextLight);
    });

    testWidgets('stops a paste at 1,000 code units', (tester) async {
      await pumpReport(tester);

      await typeComment(tester, text(1200));

      expect(
        tester
            .widget<TextField>(find.byType(TextField))
            .controller!
            .text
            .length,
        1000,
      );
    });
  });

  group('small screens', () {
    final longHandle = TestActor(
      id: 'actor-long',
      preferredUsername: 'u' * 60,
      username: 'Long',
      domain: 'a-very-long-host-name-that-has-no-break.example.org',
    );

    Future<void> expectReachable(WidgetTester tester) async {
      expect(tester.takeException(), isNull);
      final button = find.text('Send report');
      await tester.scrollUntilVisible(
        button,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.takeException(), isNull);
      expect(button.hitTestable(), findsOneWidget);
    }

    testWidgets('fit at 320 x 568 with large text', (tester) async {
      server.forwardHosts['trail|trail0000000001'] =
          'a-very-long-host-name-that-has-no-break.example.org';
      await pumpReport(
        tester,
        target: _trailBy(longHandle, name: 'N' * 120),
        size: const Size(320, 568),
        textScale: 2.0,
      );

      await expectReachable(tester);
    });

    testWidgets('fit with the keyboard open', (tester) async {
      await pumpReport(
        tester,
        target: _trailBy(longHandle, name: 'N' * 120),
        size: const Size(320, 568),
        textScale: 2.0,
        keyboard: 260,
      );

      await expectReachable(tester);
    });

    testWidgets('keep the long refusal in view above the button', (
      tester,
    ) async {
      await pumpReport(tester, size: const Size(320, 568), textScale: 2.0);
      await choose(tester, 'Spam');
      await typeComment(tester, 'Ads.');
      server.respondWith('PUT', '/report/form', 400, {
        'data': {
          'report': {'code': 'report_duplicate'},
        },
      });

      await send(tester);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(inFooter(find.text(duplicate)), findsOneWidget);
      expect(find.text('Send report').hitTestable(), findsOneWidget);
    });

    testWidgets('pin the footer when there is room', (tester) async {
      await pumpReport(tester, size: const Size(400, 800));

      final footer = find.byKey(const ValueKey('report footer'));
      expect(tester.getBottomLeft(footer).dy, 800);
      expect(
        find.descendant(
          of: find.byType(SingleChildScrollView),
          matching: footer,
        ),
        findsNothing,
      );
    });

    for (final (name, size, textScale, keyboard) in [
      ('at normal text size', const Size(402, 874), 1.0, 336.0),
      ('at 320 dp with large text', const Size(320, 696), 2.0, 260.0),
      ('in landscape', const Size(874, 402), 1.0, 200.0),
    ]) {
      testWidgets('keep the comment error above an opening keyboard $name', (
        tester,
      ) async {
        await loadAppFont();
        await pumpReport(
          tester,
          size: size,
          textScale: textScale,
          theme: AppTheme.createTheme(Brightness.light),
        );
        await choose(tester, 'Spam');
        await send(tester);
        await tester.pumpAndSettle();
        expect(focused(tester, find.byType(TextField)), isTrue);

        // The keyboard slides in over several frames.
        for (final part in [0.3, 0.7, 1.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: keyboard * part);
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.pumpAndSettle();

        final error = find.text(_commentError);
        expect(error, findsOneWidget);
        expect(
          tester.getBottomLeft(error).dy,
          lessThanOrEqualTo(size.height - keyboard),
        );
        expect(error.hitTestable(), findsOneWidget);
      });

      testWidgets('show the comment error with the keyboard already open '
          '$name', (tester) async {
        await loadAppFont();
        await pumpReport(
          tester,
          size: size,
          textScale: textScale,
          keyboard: keyboard,
          theme: AppTheme.createTheme(Brightness.light),
        );
        await choose(tester, 'Spam');
        await send(tester);
        await tester.pumpAndSettle();

        expect(find.text(_commentError).hitTestable(), findsOneWidget);
      });
    }

    testWidgets('keep the comment error in view when the phone turns', (
      tester,
    ) async {
      await loadAppFont();
      await pumpReport(
        tester,
        size: const Size(402, 874),
        keyboard: 336,
        theme: AppTheme.createTheme(Brightness.light),
      );
      await choose(tester, 'Spam');
      await send(tester);
      await tester.pumpAndSettle();

      tester.view.physicalSize = const Size(874, 402);
      tester.view.viewInsets = const FakeViewPadding(bottom: 200);
      await tester.pumpAndSettle();

      expect(find.text(_commentError).hitTestable(), findsOneWidget);
    });

    testWidgets('lift the pinned footer above the keyboard', (tester) async {
      await pumpReport(tester, size: const Size(400, 1200), keyboard: 300);

      expect(
        tester.getBottomLeft(find.byType(ElevatedButton)).dy,
        lessThanOrEqualTo(1200 - 300),
      );
    });

    testWidgets('scroll the footer with the form when there is little room', (
      tester,
    ) async {
      await pumpReport(tester, size: const Size(400, 400));
      await reveal(tester, find.text('Send report'));

      final footer = find.byKey(const ValueKey('report footer'));
      expect(
        find.descendant(
          of: find.byType(SingleChildScrollView),
          matching: footer,
        ),
        findsOneWidget,
      );
    });
  });

  group('the image', () {
    late Directory dir;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('report_screen_image');
      addTearDown(() => dir.deleteSync(recursive: true));
    });

    String photo(String name) {
      final file = File('${dir.path}/$name')
        ..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0, 0, 0, 0]);
      return file.path;
    }

    /// Real file reads finish in the real event loop; each step continues on
    /// the next pump of the fake clock.
    Future<void> settleIo(WidgetTester tester) async {
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    Future<void> attach(WidgetTester tester) async {
      final add = find.text('Add image');
      await reveal(tester, add);
      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose from gallery'));
      await tester.pump();
      await settleIo(tester);
    }

    Future<void> fill(WidgetTester tester) async {
      await choose(tester, 'Spam');
      await typeComment(tester, 'Ads.');
    }

    testWidgets('goes out as the attachment of the report', (tester) async {
      final path = photo('summit.heic');
      await pumpReport(tester, imagePicker: (_) async => XFile(path));
      await fill(tester);
      await attach(tester);

      await send(tester);
      await settleIo(tester);

      final files = (puts().single.body as FormData).files;
      expect(files.map((f) => f.key), ['attachment']);
      expect(files.single.value.filename, 'summit.heic');
      expect(files.single.value.contentType?.mimeType, 'image/jpeg');
      expect(find.text('Report sent'), findsWidgets);
    });

    testWidgets('is left out of the request when none is chosen', (
      tester,
    ) async {
      await pumpReport(tester);
      await fill(tester);

      await send(tester);
      await tester.pumpAndSettle();

      expect((puts().single.body as FormData).files, isEmpty);
    });

    testWidgets('holds back Send report while a photo is prepared', (
      tester,
    ) async {
      final answer = Completer<XFile?>();
      await pumpReport(tester, imagePicker: (_) => answer.future);
      await fill(tester);
      final add = find.text('Add image');
      await reveal(tester, add);
      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose from gallery'));
      await tester.pump();

      expect(find.text('Preparing image'), findsOneWidget);
      final button = find.widgetWithText(ElevatedButton, 'Send report');
      expect(tester.widget<ElevatedButton>(button).onPressed, isNull);

      answer.complete(null);
      await settleIo(tester);

      expect(find.text('Preparing image'), findsNothing);
      expect(tester.widget<ElevatedButton>(button).onPressed, isNotNull);
    });

    for (final entry in {
      'validation_invalid_mime_type':
          'This image format is not supported. Use JPEG, PNG or WebP.',
      'validation_file_size_limit':
          'The image is larger than 10 MB. Choose a smaller one.',
    }.entries) {
      testWidgets('the server refusing it (${entry.key}) is named under it '
          'and focuses Remove image', (tester) async {
        final path = photo('summit.jpg');
        await pumpReport(tester, imagePicker: (_) async => XFile(path));
        await fill(tester);
        await attach(tester);
        server.respondWith('PUT', '/report/form', 400, {
          'data': {
            'attachment': {'code': entry.key},
          },
        });

        await send(tester);
        await settleIo(tester);

        expect(find.text(entry.value), findsOneWidget);
        expect(inFooter(find.text(entry.value)), findsNothing);
        expect(find.text('summit.jpg'), findsOneWidget);
        expect(focused(tester, find.text('Remove image')), isTrue);
        expect(find.text('Report sent'), findsNothing);
      });
    }

    testWidgets('a 413 is the size refusal', (tester) async {
      final path = photo('summit.jpg');
      await pumpReport(tester, imagePicker: (_) async => XFile(path));
      await fill(tester);
      await attach(tester);
      server.respondWith('PUT', '/report/form', 413);

      await send(tester);
      await settleIo(tester);

      expect(
        find.text('The image is larger than 10 MB. Choose a smaller one.'),
        findsOneWidget,
      );
      expect(focused(tester, find.text('Remove image')), isTrue);
    });

    testWidgets('removing the refused image clears the line', (tester) async {
      final path = photo('summit.jpg');
      await pumpReport(tester, imagePicker: (_) async => XFile(path));
      await fill(tester);
      await attach(tester);
      server.respondWith('PUT', '/report/form', 413);
      await send(tester);
      await settleIo(tester);

      await tester.tap(find.text('Remove image'));
      await tester.pump();
      await tester.pump();

      expect(find.textContaining('larger than 10 MB'), findsNothing);
      expect(find.text('Add image'), findsOneWidget);

      await attach(tester);

      expect(find.text('summit.jpg'), findsOneWidget);
      expect(find.textContaining('larger than 10 MB'), findsNothing);
    });

    testWidgets('cannot be changed while the report is sent', (tester) async {
      final path = photo('summit.jpg');
      await pumpReport(tester, imagePicker: (_) async => XFile(path));
      await fill(tester);
      await attach(tester);
      final hold = server.hold('PUT', '/report/form');

      await send(tester);
      await settleIo(tester);

      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Remove image'))
            .onPressed,
        isNull,
      );
      hold.complete();
      await settleIo(tester);
    });

    testWidgets('keeps a long file name inside 320 dp at 200 percent', (
      tester,
    ) async {
      final path = photo('${'n' * 90}.jpg');
      await pumpReport(
        tester,
        size: const Size(320, 568),
        textScale: 2.0,
        imagePicker: (_) async => XFile(path),
      );
      await attach(tester);

      expect(tester.takeException(), isNull);
      expect(find.textContaining('nnnn'), findsOneWidget);
    });
  });

  group('the sent stage', () {
    testWidgets('fits 320 x 568 at 200 percent text with a long handle', (
      tester,
    ) async {
      final author = TestActor(
        id: 'actor-long',
        preferredUsername: 'u' * 60,
        domain: 'other.example',
      );
      await pumpReport(
        tester,
        target: _trailBy(author),
        size: const Size(320, 568),
        textScale: 2.0,
      );
      await choose(tester, 'Spam');
      await typeComment(tester, 'Ads.');

      await send(tester);
      await tester.pumpAndSettle();

      expect(find.text('Report sent'), findsOneWidget);
      expect(find.textContaining('uuuu'), findsWidgets);
      await tester.scrollUntilVisible(
        find.text('Block user'),
        80,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.takeException(), isNull);
      expect(
        tester.getTopLeft(find.text('Done')).dy,
        lessThan(tester.getTopLeft(find.text('Block user')).dy),
      );
    });

    testWidgets(
      'offers to block an author the record does not carry a block of',
      (tester) async {
        server.blockFor('user-me', _bob.id);
        await pumpReport(tester, target: _trailBy(_bob));
        await choose(tester, 'Spam');
        await typeComment(tester, 'Ads.');

        await send(tester);
        await tester.pumpAndSettle();

        expect(find.text('Report sent'), findsOneWidget);
        expect(find.text('Block user'), findsOneWidget);
      },
    );

    testWidgets('leaves the offer out when the target says the author is '
        'blocked', (tester) async {
      await pumpReport(tester, target: _trailBy(_bob).withAuthorBlocked(true));
      await choose(tester, 'Spam');
      await typeComment(tester, 'Ads.');

      await send(tester);
      await tester.pumpAndSettle();

      expect(find.text('Report sent'), findsOneWidget);
      expect(find.text('Block user'), findsNothing);
    });
  });
}
