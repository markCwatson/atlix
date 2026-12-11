import 'dart:async';

import 'package:atlix/services/async_guard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('awaitOrNull', () {
    test('returns the value when the future completes in time', () async {
      final v = await awaitOrNull(Future.value(42), const Duration(seconds: 1));
      expect(v, 42);
    });

    test(
      'returns null and reports a TimeoutException when it stalls',
      () async {
        Object? reported;
        final v = await awaitOrNull(
          Completer<int>().future, // never completes, like a stuck channel call
          const Duration(milliseconds: 20),
          onError: (e) => reported = e,
        );
        expect(v, isNull);
        expect(reported, isA<TimeoutException>());
      },
    );

    test('returns null and reports the error when the future throws', () async {
      Object? reported;
      final v = await awaitOrNull<int>(
        Future.error(StateError('map not ready')),
        const Duration(seconds: 1),
        onError: (e) => reported = e,
      );
      expect(v, isNull);
      expect(reported, isA<StateError>());
    });
  });
}
