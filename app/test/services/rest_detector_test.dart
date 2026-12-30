import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/services/rest_detector.dart';

final _t0 = DateTime.utc(2026, 12, 30, 10);
DateTime _at(num seconds) =>
    _t0.add(Duration(milliseconds: (seconds * 1000).round()));

void main() {
  late List<RestChange> changes;
  late RestDetector detector;

  setUp(() {
    changes = [];
    detector = RestDetector(changes.add);
  });

  /// A position [metres] north of the start.
  void position(
    num seconds,
    double metres, {
    double speed = 1.2,
    double accuracy = 5,
  }) => detector.addPosition(
    latitude: 48 + metres / 111195,
    longitude: 11,
    speed: speed,
    accuracy: accuracy,
    at: _at(seconds),
  );

  /// Walks at 1.2 m/s, one position every 3 seconds.
  void walk(int fromSecond, int toSecond, {double fromMetres = 0}) {
    for (var s = fromSecond; s <= toSecond; s += 3) {
      position(s, fromMetres + (s - fromSecond) * 1.2);
    }
  }

  test('a steady walk is never a rest', () {
    walk(0, 600);
    expect(changes, isEmpty);
  });

  test('a slow walk with one position every 8 seconds is never a rest', () {
    for (var i = 0; i < 60; i++) {
      position(i * 8, i * 3.6, speed: 0.45);
    }
    expect(changes, isEmpty);
  });

  test('waiting for the first position is not a rest', () {
    detector.check(_at(100));
    expect(detector.deadline, isNull);
    expect(changes, isEmpty);
  });

  test('silence after the last movement becomes a rest at the deadline', () {
    walk(0, 60);
    expect(detector.deadline, _at(70));
    detector.check(_at(69));
    expect(changes, isEmpty);

    detector.check(_at(70));
    expect(changes.single.resting, isTrue);
    expect(changes.single.at, _at(70));
    expect(detector.deadline, isNull);
  });

  test('positions without speed become a rest', () {
    walk(0, 60);
    for (var s = 61; s <= 75; s++) {
      position(s, 72, speed: 0.05);
    }
    expect(changes.single.at, _at(70));
  });

  test('walking on ends the rest, from the first position beyond 10 m', () {
    walk(0, 60); // ends at 72 m
    detector.check(_at(70));
    position(605, 77);
    expect(detector.resting, isTrue);

    position(612, 84);
    expect(detector.resting, isFalse);
    expect(changes.last.resting, isFalse);
    expect(changes.last.at, _at(612));
    expect(changes.last.positionsMissing, isFalse);
  });

  test('a rest ends without any speed reading once clearly away', () {
    walk(0, 60);
    detector.check(_at(70));
    position(605, 87, speed: double.nan);
    expect(detector.resting, isTrue);
    position(612, 93, speed: double.nan);
    expect(detector.resting, isFalse);
  });

  test('GPS noise with walking speed does not end a rest', () {
    walk(0, 60);
    detector.check(_at(70));
    for (var i = 0; i < 100; i++) {
      position(75 + i * 5, 72 + (i.isEven ? 8 : -8), speed: 1.5);
    }
    // Further out, but no further than the position is uncertain.
    position(600, 95, speed: 1.5, accuracy: 28);
    expect(detector.resting, isTrue);
    expect(changes, hasLength(1));
  });

  test('GPS noise with walking speed does not prevent a rest', () {
    walk(0, 60);
    for (var i = 0; i < 20; i++) {
      position(61 + i * 3, 72 + (i.isEven ? 4 : -4), speed: 1.0);
    }
    expect(detector.resting, isTrue);
    expect(changes, hasLength(1));
  });

  test('walking through a tunnel is reported as missing positions', () {
    walk(0, 60); // ends at 72 m
    detector.check(_at(70));
    position(360, 72 + 300 * 1.2);
    expect(changes.last.resting, isFalse);
    expect(changes.last.positionsMissing, isTrue);
  });

  test('a rest is dated back when no timer ran in the meantime', () {
    walk(0, 60);
    position(1260, 76); // the app was suspended for 20 minutes
    expect(changes.single.resting, isTrue);
    expect(changes.single.at, _at(70));

    position(1267, 84);
    expect(changes.last.resting, isFalse);
  });

  test('a tunnel with no timer running is not a rest at all', () {
    walk(0, 60);
    position(360, 72 + 300 * 1.2);
    expect(changes, isEmpty);
  });
}
