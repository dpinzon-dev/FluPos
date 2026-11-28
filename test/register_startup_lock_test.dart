import 'package:flu_pos/application/register.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  testWidgets('el arranque se recupera de SQLITE_BUSY sin reiniciar la app', (
    tester,
  ) async {
    databaseFactory = databaseFactorySqflitePlugin;
    addTearDown(() => databaseFactory = null);
    const channel = MethodChannel('com.tekartik.sqflite');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var opens = 0;
    var settingsReads = 0;
    var catalogReads = 0;
    void busy() => throw PlatformException(
      code: 'sqlite_error',
      message: 'database is locked (code 5 SQLITE_BUSY)',
    );
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'getDatabasesPath':
          return 'D:/flupos-startup-lock-test';
        case 'openDatabase':
          if (++opens == 1) busy();
          return {'id': 1};
        case 'closeDatabase':
          return null;
        case 'query':
          final sql = call.arguments['sql'] as String;
          if (sql == 'PRAGMA user_version') {
            return [
                  {'user_version': 14},
            ];
          }
          if (sql.contains('FROM settings') && ++settingsReads == 1) busy();
          if (sql.contains('FROM register') && ++catalogReads == 1) busy();
          return <Map<String, Object?>>[];
        default:
          throw StateError('Unexpected database call: ${call.method}');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final register = Register();
    addTearDown(register.dispose);
    await tester.runAsync(register.open);
    expect(opens, 2);
    expect(settingsReads, 2);
    expect(catalogReads, 3);
    expect(register.catalog, isNull);
  });
}
