import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/components/base/user_html.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/provider/api_provider.dart';

class _StubApi extends Api {
  @override
  Dio build() => Dio(BaseOptions(baseUrl: 'https://own.org/api/v1'));
}

void main() {
  late List<Uri> opened;

  setUp(() {
    opened = [];
    debugOpenExternalLink = (uri) async {
      opened.add(uri);
      return true;
    };
  });
  tearDown(() => debugOpenExternalLink = null);

  final own = Actor.mock().copyWith(isLocal: true, domain: 'own.org');
  final remote = Actor.mock().copyWith(isLocal: false, domain: 'x.org');

  /// Taps the only link of [html] and returns the profile that opened, if any.
  Future<String?> tapLink(
    WidgetTester tester,
    String html,
    Actor author,
  ) async {
    String? profile;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWith(_StubApi.new)],
        child: MaterialApp.router(
          routerConfig: GoRouter(
            routes: [
              GoRoute(
                path: '/',
                builder: (_, _) => Scaffold(
                  body: UserHtml(data: html, author: author),
                ),
              ),
              GoRoute(
                path: '/profile/:handle',
                builder: (_, state) {
                  profile = state.pathParameters['handle'];
                  return const SizedBox();
                },
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    TapGestureRecognizer? recognizer;
    for (final text in tester.widgetList<RichText>(find.byType(RichText))) {
      text.text.visitChildren((span) {
        if (span is TextSpan && span.recognizer is TapGestureRecognizer) {
          recognizer = span.recognizer! as TapGestureRecognizer;
        }
        return true;
      });
    }
    recognizer!.onTap!();
    await tester.pumpAndSettle();
    return profile;
  }

  const mention =
      '<p>Hi <a href="/profile/@anna" class="mention">@anna</a></p>';

  testWidgets('a mention opens the profile in the app', (tester) async {
    expect(await tapLink(tester, mention, own), '@anna');
    expect(opened, isEmpty);
  });

  testWidgets('a mention from another server opens the profile there', (
    tester,
  ) async {
    expect(await tapLink(tester, mention, remote), '@anna@x.org');
  });

  testWidgets('other links open in the browser', (tester) async {
    expect(
      await tapLink(tester, '<a href="https://example.org/a?b=1">x</a>', own),
      isNull,
    );
    expect(opened, [Uri.parse('https://example.org/a?b=1')]);
  });

  testWidgets('relative links belong to the server of the text', (
    tester,
  ) async {
    await tapLink(tester, '<a href="/lists">x</a>', own);
    await tapLink(tester, '<a href="/lists">x</a>', remote);
    expect(opened.join(' '), 'https://own.org/lists https://x.org/lists');
  });

  testWidgets('links that could start other apps do nothing', (tester) async {
    await tapLink(tester, '<a href="intent://x">x</a>', own);
    expect(opened, isEmpty);
  });
}
