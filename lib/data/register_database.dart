import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/data/catalog_cache.dart';
import 'package:flu_pos/data/database_retry.dart';

String registerScope(PosRecord profile) =>
    jsonEncode([profile['url'], profile['db'], profile['uid']]);

Future<Database> openRegisterDatabase({bool singleInstance = true}) =>
    retryDatabaseBusy(
      () => _openRegisterDatabase(singleInstance: singleInstance),
    );

Future<Database> _openRegisterDatabase({required bool singleInstance}) async {
  return openDatabase(
    '${await getDatabasesPath()}/flupos.db',
    singleInstance: singleInstance,
    version: 16,
    onCreate: (db, _) async {
      await db.execute(
        'CREATE TABLE active_orders (scope TEXT NOT NULL, config INTEGER NOT NULL, payload TEXT NOT NULL, PRIMARY KEY (scope, config))',
      );
      await db.execute(
        'CREATE TABLE settings (id INTEGER PRIMARY KEY, theme TEXT, symbol INTEGER, backspace INTEGER, left_handed INTEGER, weight_price INTEGER, language TEXT, quick_products TEXT, weight_grams INTEGER, printer TEXT, scanner_scale REAL, category_images INTEGER, cart_images INTEGER, hide_cop_decimals INTEGER, theme_color TEXT, scanner_mode TEXT, scanner_seconds INTEGER)',
      );
      await db.execute(
        'CREATE TABLE register (id INTEGER PRIMARY KEY, profile TEXT NOT NULL, catalog TEXT NOT NULL)',
      );
      await createCatalogChunks(db);
      await db.execute(
        'CREATE TABLE outbox (uuid TEXT PRIMARY KEY, date TEXT NOT NULL, payload TEXT NOT NULL, remote TEXT, error TEXT, blocked INTEGER NOT NULL DEFAULT 0, config INTEGER, scope TEXT NOT NULL)',
      );
      await _createTicketIndexes(db);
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
        final saved = (await db.query(
          'register',
          columns: ['id'],
        )).singleOrNull;
        if (saved != null) {
          final data =
              jsonDecode(await readLegacyCatalog(db, saved['id'] as int))
                  as PosRecord;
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
      if (oldVersion < 8) {
        final saved = (await db.query(
          'register',
          columns: ['profile'],
        )).singleOrNull;
        final scope = saved == null
            ? ''
            : registerScope(
                jsonDecode(saved['profile'] as String) as PosRecord,
              );
        await db.execute(
          "ALTER TABLE outbox ADD COLUMN scope TEXT NOT NULL DEFAULT ''",
        );
        await db.update('outbox', {'scope': scope});
        await db.execute(
          'ALTER TABLE active_orders RENAME TO legacy_active_orders',
        );
        await db.execute(
          'CREATE TABLE active_orders (scope TEXT NOT NULL, config INTEGER NOT NULL, payload TEXT NOT NULL, PRIMARY KEY (scope, config))',
        );
        await db.execute(
          'INSERT INTO active_orders (scope, config, payload) SELECT ?, config, payload FROM legacy_active_orders',
          [scope],
        );
        await db.execute('DROP TABLE legacy_active_orders');
        final settings = (await db.query('settings')).singleOrNull;
        if (settings?['quick_products'] case final String json) {
          final previous = jsonDecode(json) as PosRecord;
          await db.update('settings', {
            'quick_products': jsonEncode({
              for (final entry in previous.entries)
                '$scope:${entry.key}': entry.value,
            }),
          });
        }
      }
      if (oldVersion < 9) {
        await db.execute('ALTER TABLE settings ADD COLUMN scanner_scale REAL');
      }
      if (oldVersion < 10) {
        await db.execute(
          'ALTER TABLE settings ADD COLUMN category_images INTEGER',
        );
        await db.execute('ALTER TABLE settings ADD COLUMN cart_images INTEGER');
        await db.execute(
          'ALTER TABLE settings ADD COLUMN hide_cop_decimals INTEGER',
        );
      }
      if (oldVersion < 11) {
        await db.execute('ALTER TABLE settings ADD COLUMN theme_color TEXT');
      }
      if (oldVersion < 12) await migrateCatalogChunks(db);
      if (oldVersion < 13) await _createTicketIndexes(db);
      if (oldVersion < 14) await migrateCatalogImages(db);
      if (oldVersion < 15) {
        await db.execute('ALTER TABLE settings ADD COLUMN scanner_mode TEXT');
      }
      if (oldVersion < 16) {
        await db.execute(
          'ALTER TABLE settings ADD COLUMN scanner_seconds INTEGER',
        );
      }
    },
  );
}

Future<void> _createTicketIndexes(DatabaseExecutor db) async {
  await db.execute(
    'CREATE INDEX IF NOT EXISTS outbox_scope_date ON outbox(scope, config, date)',
  );
  await db.execute(
    'CREATE INDEX IF NOT EXISTS outbox_scope_remote ON outbox(scope, config, remote)',
  );
}
