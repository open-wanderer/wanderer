import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/cookie_jar_provider.dart';

/// Cookie jar storage that keeps everything in memory.
class MemoryCookieStorage implements Storage {
  final Map<String, String> _values = {};

  @override
  Future<void> init(bool persistSession, bool ignoreExpires) async {}

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async => _values[key] = value;

  @override
  Future<void> delete(String key) async => _values.remove(key);

  @override
  Future<void> deleteAll(List<String> keys) async => _values.clear();
}

/// Points the app documents directory at [documents].
class FakePathProvider extends PathProviderPlatform {
  FakePathProvider(this.documents);

  final String documents;

  @override
  Future<String?> getApplicationDocumentsPath() async => documents;
}

UserEntity testUser(String id) => UserEntity(
  id: id,
  collectionId: 'users',
  collectionName: 'users',
  actorId: 'actor-$id',
  username: 'tester-$id',
  preferredUsername: 'tester-$id',
  email: '$id@example.test',
  iri: 'https://example.test/users/$id',
  serverUrl: 'https://example.test',
  created: DateTime.utc(2026),
  updated: DateTime.utc(2026),
);

/// An [Auth] that starts signed in as [initial] (or signed out) and lets a
/// test sign in and out. [logout] runs the same first steps as the real one:
/// loading state, cancelling the client's pending requests, clearing the
/// cookie jar.
class TestAuth extends Auth {
  TestAuth([this.initial]);

  final UserEntity? initial;

  @override
  Future<UserEntity?> build() async => initial;

  void signIn(UserEntity user) => state = AsyncData(user);

  @override
  Future<void> logout() async {
    state = const AsyncLoading();
    ref.read(apiProvider.notifier).cancelPendingRequests();
    await ref.read(cookieJarProvider).deleteAll();
    state = const AsyncData(null);
  }
}

/// Polls [done] on the real clock until it holds.
Future<void> until(
  bool Function() done,
  String what, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out waiting for $what');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}
