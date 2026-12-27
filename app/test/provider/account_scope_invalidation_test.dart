import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/provider/device_network_provider.dart';
import 'package:wanderer/provider/glyph_sprite_cache_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/profile/profile_provider.dart';
import 'package:wanderer/provider/region/region_provider.dart';
import 'package:wanderer/provider/region/tile_repository_provider.dart';
import 'package:wanderer/provider/search/search_history_provider.dart';
import 'package:wanderer/provider/settings_provider.dart';
import 'package:wanderer/provider/trail/local_trail_provider.dart';
import 'package:wanderer/provider/trail/trail_download_state_provider.dart';
import 'package:wanderer/provider/trail/trail_library_provider.dart';
import 'package:wanderer/provider/trail/trail_sync_provider.dart';
import 'package:wanderer/provider/world_map_download_provider.dart';
import 'package:wanderer/provider/account_scope_invalidation.dart';

// ---------------------------------------------------------------------------
// Tests for account_scope_invalidation's declarative provider list and its
// invalidator — no ObjectBox store or widget tree is needed
// because invalidate() on a never-built provider is a no-op.
// ---------------------------------------------------------------------------

void main() {
  group('accountScopedProviders', () {
    test(
      'contains ownProfileProvider, settingsProvider and trailLibraryProvider',
      () {
        expect(accountScopedProviders, contains(ownProfileProvider));
        expect(accountScopedProviders, contains(settingsProvider));
        expect(accountScopedProviders, contains(trailLibraryProvider));
      },
    );

    test('contains localTrailProvider and ownLiveCaptureProvider — both '
        'resolve currentAccountId inside build() but are keyed only on '
        'localId', () {
      expect(
        accountScopedProviders,
        contains(localTrailProvider),
        reason:
            'localTrailProvider is a family keyed only on localId that '
            'resolves currentAccountId(store) inside build(). Auto-dispose '
            'only fires when the last listener goes away, and Flutter keeps '
            'pushed-under routes mounted, so without this entry a detail '
            'screen retained on the back stack across an account switch '
            "re-renders account A's not-yet-uploaded trail for account B.",
      );
      expect(
        accountScopedProviders,
        contains(ownLiveCaptureProvider),
        reason:
            'ownLiveCaptureProvider gates a DESTRUCTIVE action '
            "(trail_dropdown's _allowDelete escape hatch). A value cached "
            'across an account switch re-arms that gate for an account that '
            'did not record the trail — the exact shape this exists '
            'to eliminate.',
      );
    });

    test('contains searchHistoryProvider -- the history is per account '
        'and the search screens stay mounted under pushed routes', () {
      expect(accountScopedProviders, contains(searchHistoryProvider));
    });

    test('does not contain the world archive download, the network state or '
        'the map font cache — they belong to the device', () {
      expect(accountScopedProviders, isNot(contains(worldMapDownloadProvider)));
      expect(accountScopedProviders, isNot(contains(deviceNetworkProvider)));
      expect(accountScopedProviders, isNot(contains(glyphSpriteCacheProvider)));
    });

    test('contains no duplicate entries', () {
      expect(
        accountScopedProviders.toSet().length,
        accountScopedProviders.length,
      );
    });

    test(
      'does not contain device/server-level or in-flight-download providers',
      () {
        expect(accountScopedProviders, isNot(contains(localSettingsProvider)));
        expect(accountScopedProviders, isNot(contains(onlineStatusProvider)));
        expect(
          accountScopedProviders,
          isNot(contains(downloadingTrailIdsProvider)),
        );
      },
    );

    test('does not contain trailSyncProvider — a deliberate, test-pinned '
        'exclusion', () {
      expect(
        accountScopedProviders,
        isNot(contains(trailSyncProvider)),
        reason:
            "trailSyncProvider tracks the deferred-upload drain's "
            "in-flight local-id set. Invalidating it mid-drain would "
            "desync that set from the upload sequence's actual position "
            "(the row may already have a server id from writeServerTrailId "
            "while the notifier still thinks it is pre-create). Account "
            "scoping already lives in the drain's own owner-filtered "
            "query (selectDrainCandidates), not in cache invalidation.",
      );
    });

    test('contains no region provider — regions are shared device data', () {
      // Downloaded regions are public basemap archives shared by every
      // account on the device and must never be re-downloaded per account,
      // so no region provider may be invalidated on an auth change. These
      // were briefly listed on the mistaken theory that an account switch
      // detached region download state; the real cause was the backend
      // re-minting region record ids.
      expect(
        accountScopedProviders,
        isNot(contains(regionListNotifierProvider)),
      );
      expect(
        accountScopedProviders,
        isNot(contains(tileRepositoryStatusProvider)),
      );
    });
  });

  group('invalidateAccountScopedProvidersOn', () {
    late ProviderContainer container;

    setUp(() {
      container = ProviderContainer();
    });

    tearDown(() {
      container.dispose();
    });

    test('completes without throwing and without building any provider', () {
      expect(
        () => invalidateAccountScopedProvidersOn(container),
        returnsNormally,
      );
    });
  });
}
