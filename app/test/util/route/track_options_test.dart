import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/util/route/track_options.dart';

TrackOptionsInput input({
  bool online = true,
  bool busy = false,
  bool capture = false,
  bool persisted = false,
  bool onServer = false,
  bool canSnapSaved = false,
  bool correctable = true,
  bool storedTerrain = false,
  bool storedFileHeights = false,
  bool? terrainAvailable = true,
  bool followRoads = false,
  String? staged,
}) => (
  online: online,
  busy: busy,
  capture: capture,
  persisted: persisted,
  onServer: onServer,
  canSnapSaved: canSnapSaved,
  correctable: correctable,
  storedTerrain: storedTerrain,
  storedFileHeights: storedFileHeights,
  terrainAvailable: terrainAvailable,
  followRoads: followRoads,
  staged: staged,
);

void main() {
  group('a fresh capture', () {
    test('online it offers both switches', () {
      final o = trackOptionsFor(input(capture: true));
      expect(o.showFollowRoads, isTrue);
      expect(o.showTerrain, isTrue);
      expect(o.terrain, isFalse);
      expect(o.terrainOnUpload, isFalse);
    });

    test('offline it stages terrain heights for the upload', () {
      final off = trackOptionsFor(input(capture: true, online: false));
      expect(off.showFollowRoads, isFalse);
      expect(off.showTerrain, isTrue);

      final staged = trackOptionsFor(
        input(capture: true, online: false, staged: 'dem'),
      );
      expect(staged.terrain, isTrue);
      expect(staged.terrainOnUpload, isTrue);
    });

    test('offline with unknown terrain support it still offers it', () {
      final o = trackOptionsFor(
        input(capture: true, online: false, terrainAvailable: null),
      );
      expect(o.showTerrain, isTrue);
    });

    test('a server without terrain data hides it', () {
      final o = trackOptionsFor(input(capture: true, terrainAvailable: false));
      expect(o.showTerrain, isFalse);
      expect(o.showFollowRoads, isTrue);
    });

    test('Follow roads keeps terrain heights on and locked', () {
      final o = trackOptionsFor(
        input(capture: true, followRoads: true, staged: 'dem'),
      );
      expect(o.showTerrain, isTrue);
      expect(o.terrain, isTrue);
      expect(o.terrainEnabled, isFalse);
    });

    test('offline a snap can still be undone', () {
      final o = trackOptionsFor(
        input(capture: true, online: false, followRoads: true, staged: 'dem'),
      );
      expect(o.showFollowRoads, isTrue);
      expect(o.followRoadsEnabled, isTrue);
      expect(o.terrainOnUpload, isFalse);
    });
  });

  test('a planned route fresh from the planner offers nothing', () {
    final o = trackOptionsFor(input());
    expect(o.showFollowRoads, isFalse);
    expect(o.showTerrain, isFalse);
  });

  group('a trail on the server', () {
    test('shows its stored terrain correction as on', () {
      final o = trackOptionsFor(
        input(
          persisted: true,
          onServer: true,
          canSnapSaved: true,
          storedTerrain: true,
          storedFileHeights: true,
        ),
      );
      expect(o.terrain, isTrue);
      expect(o.showTerrain, isTrue);
      expect(o.showFollowRoads, isTrue);
    });

    test('hides the switch when Reset would have nothing to go back to', () {
      final o = trackOptionsFor(
        input(persisted: true, onServer: true, storedTerrain: true),
      );
      expect(o.showTerrain, isFalse);
    });

    test('a staged Reset shows as off and can be undone', () {
      final o = trackOptionsFor(
        input(
          persisted: true,
          onServer: true,
          storedTerrain: true,
          storedFileHeights: true,
          staged: 'file',
        ),
      );
      expect(o.terrain, isFalse);
      expect(o.showTerrain, isTrue);
    });

    test('offline only a staged choice or a snap can be undone', () {
      final idle = trackOptionsFor(
        input(
          online: false,
          persisted: true,
          onServer: true,
          canSnapSaved: true,
        ),
      );
      expect(idle.showTerrain, isFalse);
      expect(idle.showFollowRoads, isFalse);

      final staged = trackOptionsFor(
        input(online: false, persisted: true, onServer: true, staged: 'dem'),
      );
      expect(staged.showTerrain, isTrue);
      expect(staged.terrainOnUpload, isFalse);
    });

    test('a federated copy offers no terrain switch', () {
      final o = trackOptionsFor(
        input(persisted: true, onServer: true, correctable: false),
      );
      expect(o.showTerrain, isFalse);
    });
  });

  test('switches are disabled while a transform runs', () {
    final o = trackOptionsFor(input(capture: true, busy: true));
    expect(o.followRoadsEnabled, isFalse);
    expect(o.terrainEnabled, isFalse);
  });
}
