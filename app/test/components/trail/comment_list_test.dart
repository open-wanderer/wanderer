import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skeletonizer/skeletonizer.dart';
import 'package:wanderer/components/base/actor_avatar.dart';
import 'package:wanderer/components/trail/comment_card.dart';
import 'package:wanderer/components/trail/comment_editor_sheet.dart';
import 'package:wanderer/components/trail/comment_list.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';

class _StubAuth extends Auth {
  @override
  Future<UserEntity?> build() async => UserEntity(
    id: 'user-id',
    collectionId: 'users',
    collectionName: 'users',
    actorId: 'me',
    username: 'tester',
    preferredUsername: 'tester',
    email: 'tester@example.com',
    iri: 'https://example.com/u/tester',
    serverUrl: 'https://example.com',
    created: DateTime(2024),
    updated: DateTime(2024),
    avatar: null,
  );
}

class _StubOnlineStatus extends OnlineStatus {
  _StubOnlineStatus(this._online);
  final bool _online;

  @override
  bool build() => _online;
}

class _StubApi extends Api {
  _StubApi(this._dio);
  final Dio _dio;

  @override
  Dio build() => _dio;
}

Map<String, Object?> _comment(
  String id,
  String author,
  String text, {
  String updated = '2024-05-01 10:00:02.000Z',
  bool expand = true,
}) => {
  'id': id,
  'text': text,
  'author': author,
  'trail': 'trail-id',
  'created': '2024-05-01 10:00:00.000Z',
  'updated': updated,
  'iri': '',
  if (expand)
    'expand': {
      'author': {
        'id': author,
        'collectionId': '',
        'collectionName': '',
        'created': '2024-05-01 10:00:00.000Z',
        'updated': '2024-05-01 10:00:00.000Z',
        'username': author,
        'preferred_username': author,
        'domain': 'example.com',
        'iri': '',
        'inbox': '',
        'public_key': '',
        'last_fetched': '',
        'user': '',
      },
    },
};

class _CommentAdapter implements HttpClientAdapter {
  _CommentAdapter(this.comments);

  final List<Map<String, Object?>> comments;
  int writeStatus = 200;
  Completer<void>? hold;
  Completer<void>? holdList;
  final List<RequestOptions> writes = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    Object body;
    var status = 200;
    if (options.method == 'GET') {
      await holdList?.future;
      body = {
        'items': comments,
        'page': 1,
        'perPage': 30,
        'totalPages': 1,
        'totalItems': comments.length,
      };
    } else {
      writes.add(options);
      await hold?.future;
      status = writeStatus;
      body = options.method == 'DELETE'
          ? {'acknowledged': true}
          : _comment(
              options.method == 'PUT' ? 'new' : options.path.split('/').last,
              'me',
              (options.data as Map)['text'] as String,
            );
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<ProviderContainer> _pump(
  WidgetTester tester,
  _CommentAdapter adapter, {
  bool online = true,
  bool settle = true,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authProvider.overrideWith(_StubAuth.new),
        onlineStatusProvider.overrideWith(() => _StubOnlineStatus(online)),
        apiProvider.overrideWith(
          () => _StubApi(
            Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
              ..httpClientAdapter = adapter,
          ),
        ),
      ],
      child: MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: SingleChildScrollView(
            child: CommentList(trail: Trail.mock().copyWith(id: 'trail-id')),
          ),
        ),
      ),
    ),
  );
  if (settle) await tester.pumpAndSettle();
  return ProviderScope.containerOf(tester.element(find.byType(CommentList)));
}

Future<void> _openMenuItem(WidgetTester tester, String label) async {
  await tester.tap(find.byWidgetPredicate((w) => w is PopupMenuButton));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    debugAvatarImageProviderFactory = NetworkImage.new;
    debugCommentEditorBuilder = (initialValue, onChanged) => TextFormField(
      key: const ValueKey('editor'),
      initialValue: initialValue,
      onChanged: onChanged,
    );
  });
  tearDown(() {
    debugAvatarImageProviderFactory = null;
    debugCommentEditorBuilder = null;
  });

  final editor = find.byKey(const ValueKey('editor'));

  testWidgets('shows skeleton cards until the comments arrive', (tester) async {
    final adapter = _CommentAdapter([_comment('a', 'alice', '<p>First</p>')])
      ..holdList = Completer<void>();
    await _pump(tester, adapter, settle: false);
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(CommentCard), findsNWidgets(3));
    expect(
      Skeletonizer.of(tester.element(find.byType(CommentCard).first)).enabled,
      isTrue,
    );
    expect(find.text('Add a comment'), findsOneWidget);

    adapter.holdList!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(CommentCard), findsOneWidget);
    expect(find.textContaining('First', findRichText: true), findsOneWidget);
    expect(find.text('@alice@example.com'), findsOneWidget);
  });

  testWidgets('posts a comment and puts it on top', (tester) async {
    final adapter = _CommentAdapter([_comment('a', 'alice', '<p>First</p>')]);
    await _pump(tester, adapter);

    await tester.tap(find.text('Add a comment'));
    await tester.pumpAndSettle();
    await tester.enterText(editor, '<p>Hello</p>');
    await tester.pump();
    await tester.tap(find.text('Post'));
    await tester.pumpAndSettle();

    final request = adapter.writes.single;
    expect(request.method, 'PUT');
    expect(request.path, '/comment');
    expect(request.data, {
      'text': '<p>Hello</p>',
      'author': 'me',
      'trail': 'trail-id',
    });
    expect(editor, findsNothing);
    expect(
      tester.getTopLeft(find.textContaining('Hello', findRichText: true)).dy,
      lessThan(
        tester.getTopLeft(find.textContaining('First', findRichText: true)).dy,
      ),
    );
  });

  testWidgets('an empty paragraph cannot be posted', (tester) async {
    final adapter = _CommentAdapter([]);
    await _pump(tester, adapter);

    await tester.tap(find.text('Add a comment'));
    await tester.pumpAndSettle();
    await tester.enterText(editor, '<p></p>');
    await tester.pump();
    await tester.tap(find.text('Post'));
    await tester.pumpAndSettle();

    expect(adapter.writes, isEmpty);
    expect(editor, findsOneWidget);
  });

  testWidgets('a failed post keeps the sheet and its text', (tester) async {
    final adapter = _CommentAdapter([])..writeStatus = 500;
    await _pump(tester, adapter);

    await tester.tap(find.text('Add a comment'));
    await tester.pumpAndSettle();
    await tester.enterText(editor, '<p>Hello</p>');
    await tester.pump();
    await tester.tap(find.text('Post'));
    await tester.pumpAndSettle();

    expect(
      find.text('Your comment could not be saved. Try again.'),
      findsOneWidget,
    );
    expect(find.text('<p>Hello</p>'), findsOneWidget);
  });

  testWidgets('leaving with unsent text asks first', (tester) async {
    await _pump(tester, _CommentAdapter([]));

    await tester.tap(find.text('Add a comment'));
    await tester.pumpAndSettle();
    await tester.enterText(editor, '<p>Hello</p>');
    await tester.pump();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('Discard your comment?'), findsOneWidget);
    expect(editor, findsOneWidget);

    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(editor, findsNothing);
  });

  testWidgets('a post finishing under the discard dialog closes both', (
    tester,
  ) async {
    final adapter = _CommentAdapter([])..hold = Completer<void>();
    await _pump(tester, adapter);

    await tester.tap(find.text('Add a comment'));
    await tester.pumpAndSettle();
    await tester.enterText(editor, '<p>Hello</p>');
    await tester.pump();
    await tester.tap(find.text('Post'));
    await tester.pump();
    await tester.tap(find.text('Cancel'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Discard your comment?'), findsOneWidget);

    adapter.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Discard your comment?'), findsNothing);
    expect(editor, findsNothing);
    expect(find.byType(CommentList), findsOneWidget);
    expect(find.textContaining('Hello', findRichText: true), findsOneWidget);
  });

  testWidgets('only own comments have a menu, and editing one replaces it', (
    tester,
  ) async {
    final adapter = _CommentAdapter([
      _comment('a', 'alice', '<p>Hers</p>'),
      _comment('b', 'me', '<p>Mine</p>'),
    ]);
    await _pump(tester, adapter);
    expect(find.byWidgetPredicate((w) => w is PopupMenuButton), findsOneWidget);

    await _openMenuItem(tester, 'Edit');
    expect(find.text('<p>Mine</p>'), findsOneWidget);
    await tester.enterText(editor, '<p>Changed</p>');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(adapter.writes.single.method, 'POST');
    expect(adapter.writes.single.path, '/comment/b');
    expect(adapter.writes.single.data, {'text': '<p>Changed</p>'});
    expect(find.textContaining('Changed', findRichText: true), findsOneWidget);
    expect(find.textContaining('Mine', findRichText: true), findsNothing);
    expect(find.textContaining('Hers', findRichText: true), findsOneWidget);
  });

  testWidgets('deletes only after confirmation', (tester) async {
    final adapter = _CommentAdapter([_comment('b', 'me', '<p>Mine</p>')]);
    await _pump(tester, adapter);

    await _openMenuItem(tester, 'Delete');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(adapter.writes, isEmpty);

    await _openMenuItem(tester, 'Delete');
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(adapter.writes.single.method, 'DELETE');
    expect(adapter.writes.single.path, '/comment/b');
    expect(find.text('No comments so far'), findsOneWidget);
  });

  testWidgets('a failed delete keeps the comment and shows a toast', (
    tester,
  ) async {
    final adapter = _CommentAdapter([_comment('b', 'me', '<p>Mine</p>')])
      ..writeStatus = 500;
    final container = await _pump(tester, adapter);

    await _openMenuItem(tester, 'Delete');
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Mine', findRichText: true), findsOneWidget);
    expect(container.read(toastProvider).single.text, 'Error deleting comment');
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('offline shows a toast instead of the editor', (tester) async {
    final container = await _pump(tester, _CommentAdapter([]), online: false);

    await tester.tap(find.text('Add a comment'));
    await tester.pumpAndSettle();

    expect(editor, findsNothing);
    expect(container.read(toastProvider), hasLength(1));
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('cards show the full handle and mark real edits only', (
    tester,
  ) async {
    await _pump(
      tester,
      _CommentAdapter([
        _comment('a', 'alice', '<p>Untouched</p>'),
        _comment(
          'b',
          'bob',
          '<p>Reworded</p>',
          updated: '2024-05-01 10:05:00.000Z',
        ),
        _comment('c', 'hidden', '<p>No author</p>', expand: false),
      ]),
    );

    expect(find.text('@alice@example.com'), findsOneWidget);
    expect(find.textContaining('(edited)'), findsOneWidget);
    expect(
      find.textContaining('No author', findRichText: true),
      findsOneWidget,
    );
  });
}
