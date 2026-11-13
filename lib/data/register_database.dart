import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import 'package:flu_pos/domain/pos.dart';

Future<Database> openRegisterDatabase() async {
  return openDatabase(
    '${await getDatabasesPath()}/flupos.db',
    version: 7,
    onCreate: (db, _) async {
      await db.execute(
        'CREATE TABLE active_orders (config INTEGER PRIMARY KEY, payload TEXT NOT NULL)',
      );
      await db.execute(
        'CREATE TABLE settings (id INTEGER PRIMARY KEY, theme TEXT, symbol INTEGER, backspace INTEGER, left_handed INTEGER, weight_price INTEGER, language TEXT, quick_products TEXT, weight_grams INTEGER, printer TEXT)',
      );
      await db.execute(
        'CREATE TABLE register (id INTEGER PRIMARY KEY, profile TEXT NOT NULL, catalog TEXT NOT NULL)',
      );
      await db.execute(
        'CREATE TABLE outbox (uuid TEXT PRIMARY KEY, date TEXT NOT NULL, payload TEXT NOT NULL, remote TEXT, error TEXT, blocked INTEGER NOT NULL DEFAULT 0, config INTEGER)',
      );
    },
    onUpgrade: (db, oldVersion, _) async {
      if (oldVersion < 5) {
        await db.execute(
          'CREATE TABLE active_orders (config INTEGER PRIMARY KEY, payload TEXT NOT NULL)',
        );
      }
      if (oldVersion == 4) {
        await db.execute(
          'ALTER TABLE settings ADD COLUMN weight_price INTEGER',
        );
      }
      if (oldVersion < 3) {
        await db.execute(
          'CREATE TABLE settings (id INTEGER PRIMARY KEY, theme TEXT, symbol INTEGER, backspace INTEGER, left_handed INTEGER, weight_price INTEGER)',
        );
      }
      if (oldVersion == 3) {
        await db.execute('ALTER TABLE settings ADD COLUMN backspace INTEGER');
        await db.execute('ALTER TABLE settings ADD COLUMN left_handed INTEGER');
        await db.execute(
          'ALTER TABLE settings ADD COLUMN weight_price INTEGER',
        );
      }
      if (oldVersion < 2) {
        await db.execute('ALTER TABLE outbox ADD COLUMN config INTEGER');
        final saved = (await db.query('register')).singleOrNull;
        if (saved != null) {
          final data = jsonDecode(saved['catalog'] as String) as PosRecord;
          await db.update('outbox', {'config': data['config']});
        }
      }
      if (oldVersion < 6) {
        await db.execute('ALTER TABLE settings ADD COLUMN language TEXT');
        await db.execute('ALTER TABLE settings ADD COLUMN quick_products TEXT');
      }
      if (oldVersion < 7) {
        await db.execute(
          'ALTER TABLE settings ADD COLUMN weight_grams INTEGER',
        );
        await db.execute('ALTER TABLE settings ADD COLUMN printer TEXT');
      }
    },
  );
}
