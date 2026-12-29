import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/store/account_data_purge.dart';

void main() {
  group('shouldPurgeForIncomingUser', () {
    test('null cached id (fresh install / first login) is false', () {
      expect(shouldPurgeForIncomingUser(null, 'b'), isFalse);
    });

    test('same account refreshing its own session is false', () {
      expect(shouldPurgeForIncomingUser('a', 'a'), isFalse);
    });

    test('different account (a switch) is true', () {
      expect(shouldPurgeForIncomingUser('a', 'b'), isTrue);
    });
  });
}
