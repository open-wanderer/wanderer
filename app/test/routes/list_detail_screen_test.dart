import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/models/list.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/trail/list_provider.dart';
import 'package:wanderer/routes/list_detail_screen.dart';

/// Too long for one line: the title has to wrap instead of overflowing.
const _name = 'Canadian Rockies between Jasper, Lake Louise and Banff';

class _SignedOut extends Auth {
  @override
  Future<UserEntity?> build() async => null;
}

class _StubList extends ListNotifier {
  _StubList(this._list);
  final WandererList _list;

  @override
  WandererList build(String id) => _list;
}

void main() {
  testWidgets('a list without an image starts below the app bar', (
    tester,
  ) async {
    // An iPhone with a Dynamic Island; the status bar is part of the app bar.
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(402, 874);
    tester.view.padding = const FakeViewPadding(top: 59);
    addTearDown(tester.view.reset);

    final list = WandererList.mock().copyWith(
      id: 'list1',
      name: _name,
      avatar: null,
      trails: const [],
      expand: ListExpand(
        author: Actor.mock().copyWith(
          id: 'author',
          preferredUsername: 'an.unusually.long.username.for.a.hiker',
          domain: 'trails.and.summits.example.com',
        ),
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_SignedOut.new),
          unitProvider.overrideWithValue('metric'),
          listProvider('list1').overrideWith(() => _StubList(list)),
        ],
        child: const MaterialApp(
          localizationsDelegates: [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: ListDetailScreen(id: 'list1'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final appBar = tester.getRect(find.byType(AppBar));
    expect(appBar.bottom, 59 + kToolbarHeight);
    expect(
      tester.getRect(find.text(_name)).top,
      greaterThanOrEqualTo(appBar.bottom),
    );
    // A long handle is shortened instead of running off the page.
    final handle = find.textContaining('@an.unusually.long');
    expect(tester.getRect(handle).right, lessThanOrEqualTo(402 - 20));
  });
}
