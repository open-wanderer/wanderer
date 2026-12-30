import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/welcome/server_compatibility_provider.dart';
import 'package:wanderer/util/server_compatibility.dart';

const _serverUrl = 'https://example.com';

/// A restored session: signed in from disk, with no server selected on the
/// welcome screen.
class _RestoredAuth extends Auth {
  @override
  Future<UserEntity?> build() async => UserEntity(
    id: 'user-test-id',
    collectionId: 'users',
    collectionName: 'users',
    actorId: 'actor-id',
    username: 'tester',
    preferredUsername: 'tester',
    email: 'tester@example.com',
    iri: 'https://example.com/u/tester',
    serverUrl: _serverUrl,
    created: DateTime(2024),
    updated: DateTime(2024),
    avatar: null,
  );
}

class _SignedOut extends Auth {
  @override
  Future<UserEntity?> build() async => null;
}

Future<bool> _available(Auth Function() auth, {required bool terrain}) async {
  final container = ProviderContainer(
    overrides: [
      authProvider.overrideWith(auth),
      serverCompatibilityProvider(_serverUrl).overrideWith(
        (ref) async => ServerCompatibility(true, '0.22.0', terrain),
      ),
    ],
  );
  addTearDown(container.dispose);

  final sub = container.listen(terrainElevationAvailableProvider, (_, _) {});
  await container.read(authProvider.future);
  await container.read(serverCompatibilityProvider(_serverUrl).future);
  return sub.read();
}

void main() {
  test('a restored session reads terrain support from its own server', () async {
    expect(await _available(_RestoredAuth.new, terrain: true), isTrue);
  });

  test('a server without terrain data offers no correction', () async {
    expect(await _available(_RestoredAuth.new, terrain: false), isFalse);
  });

  test('nobody signed in offers no correction', () async {
    expect(await _available(_SignedOut.new, terrain: true), isFalse);
  });
}
