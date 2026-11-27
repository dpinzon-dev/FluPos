import 'package:flu_pos/data/database_retry.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

class _DatabaseFailure extends DatabaseException {
  _DatabaseFailure(super.message, this.code);
  final int? code;
  @override
  int? getResultCode() => code;
  @override
  Object? get result => null;
}

void main() {
  for (final code in [5, 6, 261, null]) {
    testWidgets('recupera un bloqueo temporal SQLite ($code)', (tester) async {
      var attempts = 0;
      final result = retryDatabaseBusy(() async {
        if (++attempts < 3) {
          throw _DatabaseFailure('database is locked', code);
        }
        return 'ready';
      });
      await tester.pump();
      expect(attempts, 1);
      await tester.pump(const Duration(milliseconds: 100));
      expect(attempts, 2);
      await tester.pump(const Duration(milliseconds: 200));
      expect(await result, 'ready');
      expect(attempts, 3);
    });
  }

  testWidgets('no espera indefinidamente si el bloqueo persiste', (
    tester,
  ) async {
    var attempts = 0;
    final failure = _DatabaseFailure('database is locked', 5);
    final result = retryDatabaseBusy<void>(() async {
      attempts++;
      throw failure;
    });
    final assertion = expectLater(result, throwsA(same(failure)));
    await tester.pump();
    for (var step = 0; step < 9; step++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await assertion;
    expect(attempts, 10);
  });

  test('no reintenta corrupción ni errores que no sean bloqueos', () async {
    for (final failure in [
      _DatabaseFailure('database disk image is malformed', 11),
      _DatabaseFailure('database is locked', 19),
      const FormatException('Catálogo incompleto'),
    ]) {
      var attempts = 0;
      await expectLater(
        retryDatabaseBusy<void>(() async {
          attempts++;
          throw failure;
        }),
        throwsA(same(failure)),
      );
      expect(attempts, 1);
    }
  });
}
