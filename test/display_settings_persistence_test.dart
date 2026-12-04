import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/domain/scanner_mode.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  testWidgets(
    'migra ajustes anteriores y conserva las opciones de visualización',
    (tester) async {
      databaseFactory = databaseFactorySqflitePlugin;
      addTearDown(() => databaseFactory = null);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('com.tekartik.sqflite');
      final migrations = <String>[];
      Map<String, Object?>? settings;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'getDatabasesPath':
            return 'D:/flupos-display-settings-test';
          case 'openDatabase':
            return {'id': 1};
          case 'query':
            final sql = call.arguments['sql'] as String;
            if (sql == 'PRAGMA user_version') {
              return [
                {'user_version': 9},
              ];
            }
            if (sql.contains('FROM settings') && settings != null) {
              return [settings!];
            }
            return <Map<String, Object?>>[];
          case 'execute':
            final sql = call.arguments['sql'] as String;
            if (sql.startsWith('ALTER TABLE settings')) migrations.add(sql);
            return call.arguments['inTransaction'] == true
                ? {'transactionId': 1}
                : null;
          case 'insert':
            final sql = call.arguments['sql'] as String;
            final columns = RegExp(
              r'\(([^)]+)\) VALUES',
            ).firstMatch(sql)!.group(1)!.split(',').map((key) => key.trim());
            settings = Map.fromIterables(
              columns,
              (call.arguments['arguments'] as List).cast<Object?>(),
            );
            return 1;
          default:
            throw StateError('Unexpected database call: ${call.method}');
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final register = Register();
      addTearDown(register.dispose);
      await register.open();
      expect(migrations, hasLength(6));
      expect(
        migrations,
        contains('ALTER TABLE settings ADD COLUMN scanner_mode TEXT'),
      );
      expect(register.scannerMode, ScannerMode.tap);
      expect(register.scannerSeconds, 8);
      expect(
        migrations,
        contains('ALTER TABLE settings ADD COLUMN scanner_seconds INTEGER'),
      );
      expect(register.themeColor, 'wine');
      expect(register.showCategoryImages, isFalse);
      expect(register.showCartImages, isFalse);
      expect(register.hideCopDecimals, isFalse);
      await register.saveSettings(
        categoryImages: true,
        cartImages: true,
        hideDecimals: true,
        color: 'blue',
        scanMode: ScannerMode.hold,
        scanSeconds: 12,
      );
      final restored = Register();
      addTearDown(restored.dispose);
      await restored.open();
      expect(restored.showCategoryImages, isTrue);
      expect(restored.showCartImages, isTrue);
      expect(restored.hideCopDecimals, isTrue);
      expect(restored.themeColor, 'blue');
      expect(restored.scannerMode, ScannerMode.hold);
      expect(restored.scannerSeconds, 12);
      await restored.saveSettings(scanMode: ScannerMode.automatic);
      final automatic = Register();
      addTearDown(automatic.dispose);
      await automatic.open();
      expect(automatic.scannerMode, ScannerMode.automatic);
      expect(automatic.scannerSeconds, 12);
      await automatic.saveSettings(scanMode: ScannerMode.tap);
      final tap = Register();
      addTearDown(tap.dispose);
      await tap.open();
      expect(tap.scannerMode, ScannerMode.tap);
      expect(tap.scannerSeconds, 12);
      expect(parseScannerMode('invalid'), ScannerMode.tap);
    },
  );

  test('la duración usa ocho segundos si falta o está fuera del rango', () {
    for (final invalid in [null, '12', 2, 31, -1]) {
      expect(parseScannerSeconds(invalid), 8);
    }
    for (final valid in [3, 8, 12, 30]) {
      expect(parseScannerSeconds(valid), valid);
    }
  });
}
