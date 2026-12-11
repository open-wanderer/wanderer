import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/cookie_jar_provider.dart';
import 'package:wanderer/provider/device_network_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/world_map_download_provider.dart';
import 'package:wanderer/services/world_archive_download.dart';
import 'package:wanderer/store/account_data_purge.dart';
import 'package:wanderer/util/region/file_path.dart';

import '../services/archive_test_server.dart';
import 'world_map_test_support.dart';

const _wifi = (network: 'en0', unmeteredWifi: true);
const _metered = (network: 'cell0', unmeteredWifi: false);

const _notNow = WorldArchiveResult.notNow;
const _progressed = WorldArchiveResult.progressed;
const _ready = WorldArchiveResult.ready;
const _unusable = WorldArchiveResult.unusable;

class _Network extends DeviceNetwork {
  @override
  NetworkState? build() => null;

  void set(NetworkState? value) => state = value;
}

class _PendingAuth extends Auth {
  @override
  Future<UserEntity?> build() => Completer<UserEntity?>().future;
}

/// Archive attempts and font passes answer from scripts and are recorded.
class _Scripted extends WorldMapDownload {
  _Scripted(this.clock, this.script, this.fonts);

  final DateTime Function() clock;
  final FutureOr<WorldArchiveResult> Function(int index, CancelToken token)
  script;
  final FutureOr<bool> Function(int index, CancelToken token) fonts;
  final times = <DateTime>[];
  final tokens = <CancelToken>[];
  final fontTimes = <DateTime>[];
  final fontTokens = <CancelToken>[];

  /// `fonts` or `archive`, in the order the jobs started.
  final order = <String>[];
  var _running = 0;
  var maxRunning = 0;

  int get attempts => times.length;
  int get fontPasses => fontTimes.length;

  @override
  Future<bool> warmFonts(CancelToken token) async {
    final index = fontTimes.length;
    fontTimes.add(clock());
    fontTokens.add(token);
    order.add('fonts');
    return fonts(index, token);
  }

  @override
  DateTime now() => clock();

  @override
  Future<WorldArchiveResult> attempt(CancelToken token) async {
    final index = times.length;
    times.add(clock());
    tokens.add(token);
    order.add('archive');
    maxRunning = max(maxRunning, ++_running);
    try {
      return await script(index, token);
    } finally {
      _running--;
    }
  }
}

class _Harness {
  _Harness(
    this.tester, {
    UserEntity? user,
    NetworkState? network = _wifi,
    Auth? auth,
    FutureOr<WorldArchiveResult> Function(int, CancelToken)? script,
    FutureOr<bool> Function(int, CancelToken)? fonts,
  }) {
    download = _Scripted(
      () => tester.binding.clock.now().add(skew),
      (i, t) {
        final scripted = script;
        return scripted == null ? _notNow : scripted(i, t);
      },
      (i, t) {
        final scripted = fonts;
        return scripted == null ? true : scripted(i, t);
      },
    );
    container = ProviderContainer(
      overrides: [
        cookieJarProvider.overrideWithValue(
          PersistCookieJar(storage: MemoryCookieStorage()),
        ),
        authProvider.overrideWith(() => auth ?? TestAuth(user)),
        deviceNetworkProvider.overrideWith(_Network.new),
        worldMapDownloadProvider.overrideWith(() => download),
      ],
    );
    if (network != null) setNetwork(network);
    container.read(worldMapDownloadProvider.notifier);
  }

  final WidgetTester tester;
  late final _Scripted download;
  late final ProviderContainer container;

  /// How far the clock the coordinator reads is ahead of the test clock.
  Duration skew = Duration.zero;

  TestAuth get auth => container.read(authProvider.notifier) as TestAuth;

  OnlineStatus get online => container.read(onlineStatusProvider.notifier);

  void setNetwork(NetworkState? value) =>
      (container.read(deviceNetworkProvider.notifier) as _Network).set(value);

  /// Moves the test clock and lets the code that waits on it run.
  Future<void> pump(Duration d) => tester.pump(d);

  void dispose() => container.dispose();
}

Future<_Harness> _start(
  WidgetTester tester, {
  String? user = 'user1',
  NetworkState? network = _wifi,
  Auth? auth,
  FutureOr<WorldArchiveResult> Function(int, CancelToken)? script,
  FutureOr<bool> Function(int, CancelToken)? fonts,
}) async {
  final harness = _Harness(
    tester,
    user: user == null ? null : testUser(user),
    network: network,
    auth: auth,
    script: script,
    fonts: fonts,
  );
  await tester.pump();
  return harness;
}

const _tenSeconds = Duration(seconds: 10);
const _oneMinute = Duration(minutes: 1);
const _fifteenMinutes = Duration(minutes: 15);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('timing', () {
    testWidgets('starts 10 seconds after the conditions became true', (
      tester,
    ) async {
      final h = await _start(tester);

      await h.pump(const Duration(seconds: 9, milliseconds: 900));
      expect(h.download.attempts, 0);
      await h.pump(const Duration(milliseconds: 100));
      expect(h.download.attempts, 1);

      h.dispose();
    });

    testWidgets('a failed attempt is repeated 15 minutes later, not before, '
        'also when resume is called in between', (tester) async {
      final h = await _start(tester, script: (_, _) => _notNow);
      await h.pump(_tenSeconds);
      expect(h.download.attempts, 1);

      await h.pump(const Duration(minutes: 7));
      h.download.resume();
      await h.pump(const Duration(minutes: 7, seconds: 59));
      expect(h.download.attempts, 1);
      await h.pump(const Duration(seconds: 1));
      expect(h.download.attempts, 2);
      expect(
        h.download.times[1].difference(h.download.times[0]),
        _fifteenMinutes,
      );

      h.dispose();
    });

    testWidgets('an interrupted attempt that gained data is repeated after '
        'one minute', (tester) async {
      final h = await _start(tester, script: (_, _) => _progressed);
      await h.pump(_tenSeconds);

      await h.pump(const Duration(seconds: 59));
      expect(h.download.attempts, 1);
      await h.pump(const Duration(seconds: 1));
      expect(h.download.attempts, 2);
      expect(h.download.times[1].difference(h.download.times[0]), _oneMinute);

      h.dispose();
    });

    for (final result in [_ready, _unusable]) {
      testWidgets('$result ends the attempts for good', (tester) async {
        final h = await _start(tester, script: (_, _) => result);
        await h.pump(_tenSeconds);
        expect(h.download.attempts, 1);

        await h.pump(const Duration(days: 1));
        h.download.resume();
        h.setNetwork(_metered);
        await h.pump(const Duration(minutes: 1));
        h.setNetwork(_wifi);
        await h.pump(const Duration(days: 1));
        h.download.resume();
        await h.pump(const Duration(days: 1));
        expect(h.download.attempts, 1);

        h.dispose();
      });
    }

    testWidgets('a phone that slept past the pause tries 10 seconds after '
        'resume', (tester) async {
      final h = await _start(tester, script: (_, _) => _notNow);
      await h.pump(_tenSeconds);
      expect(h.download.attempts, 1);

      h.skew = const Duration(minutes: 20);
      h.download.resume();
      await h.pump(const Duration(seconds: 9));
      expect(h.download.attempts, 1);
      await h.pump(const Duration(seconds: 1));
      expect(h.download.attempts, 2);

      h.dispose();
    });

    testWidgets('disposing the container leaves no timer and cancels the '
        'running request', (tester) async {
      final running = Completer<WorldArchiveResult>();
      final h = await _start(
        tester,
        script: (i, _) => i == 0 ? running.future : _notNow,
      );
      await h.pump(_tenSeconds);
      expect(h.download.attempts, 1);

      h.dispose();
      expect(h.download.tokens.single.isCancelled, isTrue);
      running.complete(_progressed);
      await h.pump(const Duration(days: 1));
      expect(h.download.attempts, 1);

      final pausing = await _start(tester, script: (_, _) => _notNow);
      await pausing.pump(_tenSeconds);
      pausing.dispose();
      await pausing.pump(const Duration(days: 1));
      expect(pausing.download.attempts, 1);
    });
  });

  group('Wi-Fi', () {
    testWidgets('ending Wi-Fi cancels the request at once; Wi-Fi back before '
        'it ended leads to one new attempt, never two at a time', (
      tester,
    ) async {
      final running = Completer<WorldArchiveResult>();
      final h = await _start(
        tester,
        script: (i, _) => i == 0 ? running.future : _notNow,
      );
      await h.pump(_tenSeconds);
      expect(h.download.attempts, 1);
      expect(h.download.tokens[0].isCancelled, isFalse);

      h.setNetwork(_metered);
      expect(h.download.tokens[0].isCancelled, isTrue);
      await h.pump(const Duration(seconds: 3));
      h.setNetwork(_wifi);
      await h.pump(const Duration(seconds: 30));
      expect(h.download.attempts, 1);

      running.complete(_progressed);
      await h.pump(const Duration(seconds: 9));
      expect(h.download.attempts, 1);
      await h.pump(const Duration(seconds: 1));
      expect(h.download.attempts, 2);
      expect(h.download.maxRunning, 1);

      await h.pump(const Duration(hours: 1));
      h.dispose();
    });

    testWidgets('Wi-Fi gone for good after the cancel starts nothing', (
      tester,
    ) async {
      final running = Completer<WorldArchiveResult>();
      final h = await _start(tester, script: (_, _) => running.future);
      await h.pump(_tenSeconds);
      h.setNetwork(_metered);
      running.complete(_progressed);
      await h.pump(const Duration(days: 1));
      expect(h.download.attempts, 1);

      h.dispose();
    });

    testWidgets('a flapping network within 10 seconds leads to one attempt', (
      tester,
    ) async {
      final h = await _start(tester, network: null);
      for (var i = 0; i < 20; i++) {
        h.setNetwork(i.isEven ? _wifi : _metered);
        await h.pump(const Duration(milliseconds: 300));
      }
      h.setNetwork(_wifi);
      await h.pump(const Duration(seconds: 9));
      expect(h.download.attempts, 0);
      await h.pump(const Duration(seconds: 1));
      expect(h.download.attempts, 1);

      await h.pump(const Duration(seconds: 5));
      expect(h.download.attempts, 1);
      h.dispose();
    });

    testWidgets('Wi-Fi back during a 15 minute pause leads to an attempt '
        'after 10 seconds', (tester) async {
      final h = await _start(tester);
      await h.pump(_tenSeconds);
      expect(h.download.attempts, 1);

      await h.pump(const Duration(minutes: 2));
      h.setNetwork(_metered);
      await h.pump(const Duration(minutes: 1));
      h.setNetwork(_wifi);
      await h.pump(const Duration(seconds: 9));
      expect(h.download.attempts, 1);
      await h.pump(const Duration(seconds: 1));
      expect(h.download.attempts, 2);

      h.dispose();
    });
  });

  group('sign-in', () {
    testWidgets('nobody signed in: no attempt', (tester) async {
      final h = await _start(tester, user: null);
      await h.pump(const Duration(hours: 1));
      expect(h.download.attempts, 0);

      h.dispose();
    });

    testWidgets('a sign-in that is still loading: no attempt', (tester) async {
      final h = await _start(tester, auth: _PendingAuth());
      await h.pump(const Duration(hours: 1));
      expect(h.download.attempts, 0);

      h.dispose();
    });

    testWidgets('signing in starts an attempt after 10 seconds', (
      tester,
    ) async {
      final h = await _start(tester, user: null);
      await h.pump(const Duration(minutes: 5));
      h.auth.signIn(testUser('user1'));
      await h.pump(const Duration(seconds: 9));
      expect(h.download.attempts, 0);
      await h.pump(const Duration(seconds: 1));
      expect(h.download.attempts, 1);

      h.dispose();
    });

    testWidgets('signing in again during a 15 minute pause leads to an attempt '
        'after 10 seconds', (tester) async {
      final h = await _start(tester);
      await h.pump(_tenSeconds);
      expect(h.download.attempts, 1);

      await h.pump(const Duration(minutes: 3));
      await h.auth.logout();
      await h.pump(const Duration(minutes: 1));
      expect(h.download.attempts, 1);
      h.auth.signIn(testUser('user2'));
      await h.pump(const Duration(seconds: 9));
      expect(h.download.attempts, 1);
      await h.pump(const Duration(seconds: 1));
      expect(h.download.attempts, 2);

      h.dispose();
    });

    testWidgets('the auth state turning to loading cancels the request in the '
        'same call', (tester) async {
      final running = Completer<WorldArchiveResult>();
      final h = await _start(tester, script: (_, _) => running.future);
      await h.pump(_tenSeconds);
      expect(h.download.tokens.single.isCancelled, isFalse);

      unawaited(h.auth.logout());
      expect(h.download.tokens.single.isCancelled, isTrue);

      running.complete(_progressed);
      await h.pump(const Duration(days: 1));
      expect(h.download.attempts, 1);
      h.dispose();
    });
  });

  group('online status', () {
    testWidgets('turning online during a 15 minute pause leads to an attempt '
        'after 10 seconds', (tester) async {
      final h = await _start(tester);
      await h.pump(_tenSeconds);
      await h.pump(const Duration(minutes: 2));
      h.online.markOffline();
      await h.pump(const Duration(minutes: 2));
      expect(h.download.attempts, 1);

      h.online.markOnline();
      await h.pump(const Duration(seconds: 9));
      expect(h.download.attempts, 1);
      await h.pump(const Duration(seconds: 1));
      expect(h.download.attempts, 2);

      h.dispose();
    });

    testWidgets('going offline while an attempt runs cancels nothing', (
      tester,
    ) async {
      final running = Completer<WorldArchiveResult>();
      final h = await _start(tester, script: (_, _) => running.future);
      await h.pump(_tenSeconds);

      h.online.markOffline();
      await h.pump(const Duration(minutes: 5));
      expect(h.download.tokens.single.isCancelled, isFalse);

      running.complete(_ready);
      await h.pump(const Duration(days: 1));
      expect(h.download.attempts, 1);
      h.dispose();
    });

    testWidgets('an attempt that is due runs although the status is offline', (
      tester,
    ) async {
      final h = await _start(tester);
      h.online.markOffline();
      await h.pump(_tenSeconds);
      expect(h.download.attempts, 1);
      await h.pump(_fifteenMinutes);
      expect(h.download.attempts, 2);

      h.dispose();
    });

    testWidgets('the status turning online because of the running attempt '
        'starts no extra attempt', (tester) async {
      final running = Completer<WorldArchiveResult>();
      late final _Harness h;
      h = await _start(
        tester,
        script: (i, _) {
          if (i == 0) return _notNow;
          h.online.markOnline();
          return running.future;
        },
      );
      await h.pump(_tenSeconds);
      expect(h.download.attempts, 1);

      h.online.markOffline();
      await h.pump(_fifteenMinutes);
      expect(h.download.attempts, 2);

      await h.pump(const Duration(minutes: 2));
      expect(h.download.attempts, 2);
      expect(h.download.maxRunning, 1);

      running.complete(_notNow);
      await h.pump(const Duration(minutes: 14));
      expect(h.download.attempts, 2);
      await h.pump(const Duration(minutes: 1));
      expect(h.download.attempts, 3);

      h.dispose();
    });
  });

  group('fonts and archive', () {
    testWidgets('both succeed: fonts, then archive, then nothing', (
      tester,
    ) async {
      final h = await _start(tester, script: (_, _) => _ready);
      await h.pump(_tenSeconds);

      expect(h.download.order, ['fonts', 'archive']);
      await h.pump(const Duration(days: 1));
      h.download.resume();
      await h.pump(const Duration(days: 1));
      expect(h.download.order, ['fonts', 'archive']);

      h.dispose();
    });

    testWidgets('fonts fail, archive ready: only the fonts run again after 15 '
        'minutes', (tester) async {
      final h = await _start(
        tester,
        script: (_, _) => _ready,
        fonts: (i, _) => i > 0,
      );
      await h.pump(_tenSeconds);
      expect(h.download.order, ['fonts', 'archive']);

      await h.pump(const Duration(minutes: 14, seconds: 59));
      expect(h.download.fontPasses, 1);
      await h.pump(const Duration(seconds: 1));
      expect(h.download.order, ['fonts', 'archive', 'fonts']);
      expect(
        h.download.fontTimes[1].difference(h.download.fontTimes[0]),
        _fifteenMinutes,
      );

      await h.pump(const Duration(days: 1));
      expect(h.download.order, ['fonts', 'archive', 'fonts']);
      h.dispose();
    });

    testWidgets('fonts complete, archive not now: only the archive runs again '
        'after 15 minutes', (tester) async {
      final h = await _start(
        tester,
        script: (i, _) => i == 0 ? _notNow : _ready,
      );
      await h.pump(_tenSeconds);
      expect(h.download.order, ['fonts', 'archive']);

      await h.pump(_fifteenMinutes);
      expect(h.download.order, ['fonts', 'archive', 'archive']);

      await h.pump(const Duration(days: 1));
      expect(h.download.order, ['fonts', 'archive', 'archive']);
      h.dispose();
    });

    testWidgets('archive unusable, fonts fail: only the fonts run again', (
      tester,
    ) async {
      final h = await _start(
        tester,
        script: (_, _) => _unusable,
        fonts: (i, _) => i > 1,
      );
      await h.pump(_tenSeconds);
      expect(h.download.order, ['fonts', 'archive']);

      await h.pump(_fifteenMinutes);
      await h.pump(_fifteenMinutes);
      expect(h.download.order, ['fonts', 'archive', 'fonts', 'fonts']);

      await h.pump(const Duration(days: 1));
      expect(h.download.attempts, 1);
      expect(h.download.fontPasses, 3);
      h.dispose();
    });

    testWidgets('fonts fail, archive progressed: both run again after one '
        'minute', (tester) async {
      final h = await _start(
        tester,
        script: (i, _) => i == 0 ? _progressed : _ready,
        fonts: (i, _) => i > 0,
      );
      await h.pump(_tenSeconds);
      expect(h.download.order, ['fonts', 'archive']);

      await h.pump(const Duration(seconds: 59));
      expect(h.download.order, ['fonts', 'archive']);
      await h.pump(const Duration(seconds: 1));
      expect(h.download.order, ['fonts', 'archive', 'fonts', 'archive']);
      expect(
        h.download.fontTimes[1].difference(h.download.fontTimes[0]),
        _oneMinute,
      );

      h.dispose();
    });

    testWidgets('Wi-Fi ending during the fonts cancels the token and the '
        'archive does not start', (tester) async {
      final running = Completer<bool>();
      final h = await _start(
        tester,
        fonts: (i, _) => i == 0 ? running.future : true,
      );
      await h.pump(_tenSeconds);
      expect(h.download.order, ['fonts']);

      h.setNetwork(_metered);
      expect(h.download.fontTokens.single.isCancelled, isTrue);
      running.complete(false);
      await h.pump(const Duration(days: 1));
      expect(h.download.attempts, 0);

      h.setNetwork(_wifi);
      await h.pump(_tenSeconds);
      expect(h.download.order, ['fonts', 'fonts', 'archive']);
      h.dispose();
    });

    testWidgets('both jobs get the same token', (tester) async {
      final h = await _start(tester, script: (_, _) => _ready);
      await h.pump(_tenSeconds);

      expect(h.download.fontTokens.single, same(h.download.tokens.single));
      h.dispose();
    });

    testWidgets('fonts that throw leave the archive alone', (tester) async {
      final h = await _start(
        tester,
        script: (_, _) => _ready,
        fonts: (i, _) => i == 0 ? throw StateError('boom') : true,
      );
      await h.pump(_tenSeconds);

      expect(h.download.order, ['fonts', 'archive']);
      await h.pump(_fifteenMinutes);
      expect(h.download.order, ['fonts', 'archive', 'fonts']);
      h.dispose();
    });
  });

  group('over real HTTP', () {
    late Directory documents;
    late ArchiveTestServer server;
    late PersistCookieJar jar;
    final containers = <ProviderContainer>[];
    final world = File('test/fixtures/pmtiles/world.pmtiles').readAsBytesSync();

    setUp(() async {
      HttpOverrides.global = null;
      documents = Directory.systemTemp.createTempSync('world_download_retry_');
      PathProviderPlatform.instance = FakePathProvider(documents.path);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('disk_space_2'),
            (call) async => 10000.0,
          );
      server = await ArchiveTestServer.start(Uint8List.fromList(world));
      jar = PersistCookieJar(storage: MemoryCookieStorage());
    });

    tearDown(() async {
      for (final container in containers) {
        container.dispose();
      }
      containers.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('disk_space_2'), null);
      await server.close();
      documents.deleteSync(recursive: true);
    });

    _Real start() {
      final download = _Real();
      final container = ProviderContainer(
        overrides: [
          cookieJarProvider.overrideWithValue(jar),
          authProvider.overrideWith(() => TestAuth(testUser('user1'))),
          deviceNetworkProvider.overrideWith(_Network.new),
          worldMapDownloadProvider.overrideWith(() => download),
        ],
      );
      containers.add(container);
      container.read(apiProvider.notifier).updateBaseUrl(server.serverUrl);
      download.container = container;
      container.read(worldMapDownloadProvider.notifier);
      (container.read(deviceNetworkProvider.notifier) as _Network).set(_wifi);
      return download;
    }

    final archive = () => File(worldArchivePath(documents.path));
    final partial = () => File('${archive().path}.part');

    test('signing out stops the request, keeps what arrived, and signing in '
        'as another user continues the file', () async {
      server.stallAfter = 100;
      final download = start();
      final auth = download.container.read(authProvider.notifier) as TestAuth;
      await until(
        () => partial().existsSync() && partial().lengthSync() == 100,
        'the first bytes',
      );

      await auth.logout();
      await until(() => download.results.isNotEmpty, 'the request to end');
      expect(download.results.single, _progressed);
      await until(() => server.abortedResponses > 0, 'the connection to close');

      await purgeAccountScopedDirectories(documents.path);
      expect(partial().lengthSync(), 100);
      expect(File('${partial().path}.json').existsSync(), isTrue);
      expect(archive().existsSync(), isFalse);
      final requestsBefore = server.requests.length;

      server.stallAfter = null;
      auth.signIn(testUser('user2'));
      await until(() => archive().existsSync(), 'the world archive');
      await until(() => download.results.length == 2, 'the second attempt');
      expect(download.results.last, _ready);
      expect(archive().readAsBytesSync(), world);
      expect(server.requests, hasLength(requestsBefore + 1));
      expect(server.requests.last.header('range'), 'bytes=100-');

      await auth.logout();
      await purgeAccountScopedDirectories(documents.path);
      auth.signIn(testUser('user3'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      auth.signIn(testUser('user1'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(server.requests, hasLength(requestsBefore + 1));
      expect(download.attempts, 2);
      expect(archive().readAsBytesSync(), world);
    });

    test('an answer that arrives while signed in stores its cookie', () async {
      server.setCookie = 'pb_auth=late; Path=/';
      final download = start();
      await until(() => download.results.isNotEmpty, 'the attempt to end');

      expect(
        await jar.loadForRequest(Uri.parse(server.serverUrl)),
        hasLength(1),
      );
    });

    test(
      'an answer that arrives after the sign-out stores no cookie',
      () async {
        final release = Completer<void>();
        server.hold = release.future;
        server.setCookie = 'pb_auth=late; Path=/';
        final download = start();
        final auth = download.container.read(authProvider.notifier) as TestAuth;
        await until(() => server.requests.isNotEmpty, 'the request to arrive');

        await auth.logout();
        release.complete();
        await until(() => download.results.isNotEmpty, 'the request to end');
        await Future<void>.delayed(const Duration(milliseconds: 200));

        expect(await jar.loadForRequest(Uri.parse(server.serverUrl)), isEmpty);
      },
    );
  });
}

class _Real extends WorldMapDownload {
  late ProviderContainer container;
  int attempts = 0;
  final results = <WorldArchiveResult>[];

  @override
  Duration get startDelay => Duration.zero;

  @override
  Future<bool> warmFonts(CancelToken token) async => true;

  @override
  Future<WorldArchiveResult> attempt(CancelToken token) async {
    attempts++;
    final result = await super.attempt(token);
    results.add(result);
    return result;
  }
}
