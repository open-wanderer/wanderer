import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/services/arrival_alert.dart';

void main() {
  late int alerts;
  setUp(() => alerts = 0);

  ArrivalAlert alert({bool alreadyArrived = false, bool enabled = true}) =>
      ArrivalAlert(
        alreadyArrived: alreadyArrived,
        isEnabled: () => enabled,
        onArrived: () => alerts++,
      );

  test('alerts once on arrival', () {
    final subject = alert()..onPosition(arrived: false, paused: false);
    expect(alerts, 0);

    subject
      ..onPosition(arrived: true, paused: false)
      ..onPosition(arrived: true, paused: false);
    expect(alerts, 1);
  });

  test('stays silent when resumed after the arrival', () {
    alert(alreadyArrived: true).onPosition(arrived: true, paused: false);
    expect(alerts, 0);
  });

  test('an arrival during a pause does not alert later either', () {
    alert()
      ..onPosition(arrived: true, paused: true)
      ..onPosition(arrived: true, paused: false);
    expect(alerts, 0);
  });

  test('stays silent when switched off', () {
    alert(enabled: false).onPosition(arrived: true, paused: false);
    expect(alerts, 0);
  });
}
