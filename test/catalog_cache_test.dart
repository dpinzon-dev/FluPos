import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flu_pos/data/catalog_cache.dart';
import 'package:sqflite/sqflite.dart';
import 'support/native_sqlite.dart';

/// Commit an update after the first page, before the reader gets the next one.
class _ConcurrentCache implements DatabaseExecutor {
  _ConcurrentCache(this.db, this.change);
  final NativeSqlite db;
  final Future<void> Function() change;
  bool changed = false;

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async {
    final result = await db.query(
      table,
      distinct: distinct,
      columns: columns,
      where: where,
      whereArgs: whereArgs,
      groupBy: groupBy,
      having: having,
      orderBy: orderBy,
      limit: limit,
      offset: offset,
    );
    if (table == 'catalog_chunks' && !changed) {
      changed = true;
      await change();
    }
    return result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late NativeSqlite db;
  const profile = '{"uid":17,"db":"caja","url":"https://odoo.test"}';
  final large = jsonEncode({
    'config': 7,
    'products': [
      for (var index = 0; index < 100; index++)
        {
          'id': index,
          'display_name': 'Piña, café y 🧀 $index',
          'image_128': 'x' * 65531,
        },
    ],
  });
  setUp(() async {
    db = NativeSqlite();
    await db.execute(
      'CREATE TABLE register (id INTEGER PRIMARY KEY, profile TEXT NOT NULL, catalog TEXT NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE outbox (uuid TEXT PRIMARY KEY, payload TEXT)',
    );
    await db.execute('CREATE TABLE active_orders (scope TEXT, payload TEXT)');
    await db.insert('outbox', {
      'uuid': 'pending-sale',
      'payload': '{"total":5800}',
    });
    await db.insert('active_orders', {
      'scope': 'cashier',
      'payload': '{"items":{"10":2}}',
    });
    await db.insert('register', {
      'id': 1,
      'profile': profile,
      'catalog': large,
    });
  });
  tearDown(() => db.close());

  test(
    'lee sin solicitar bloqueo de escritura mientras otra conexión escribe',
    () async {
      final directory = await Directory.systemTemp.createTemp('flupos-lock-');
      final writer = NativeSqlite(databasePath: '${directory.path}/test.db');
      final reader = NativeSqlite(databasePath: '${directory.path}/test.db');
      try {
        await writer.execute(
          'CREATE TABLE register (id INTEGER PRIMARY KEY, profile TEXT, catalog TEXT)',
        );
        await createCatalogChunks(writer);
        await writer.transaction(
          (db) => writeCachedRegister(db, profile, large),
        );
        await writer.execute('BEGIN IMMEDIATE');
        try {
          await expectLater(
            reader.execute('BEGIN IMMEDIATE'),
            throwsStateError,
          );
          final recovered = await loadCachedRegister(reader, includeImages: true);
          expect(recovered!['catalog'], large);
        } finally {
          await writer.execute('ROLLBACK');
        }
      } finally {
        reader.close();
        writer.close();
        await directory.delete(recursive: true);
      }
    },
  );

  test(
    'descarta bloques mezclados si el catálogo cambia durante la lectura',
    () async {
      await db.transaction(migrateCatalogChunks);
      final fresh = large.replaceAll('xxxxx', 'yyyyy');
      final concurrent = _ConcurrentCache(
        db,
        () => db.transaction((db) => writeCachedRegister(db, profile, fresh)),
      );
      final saved = await loadCachedRegister(concurrent, includeImages: true);
      expect(saved!['catalog'], fresh);
    },
  );

  test('respeta un cierre de sesión durante la lectura del catálogo', () async {
    await db.transaction(migrateCatalogChunks);
    final concurrent = _ConcurrentCache(
      db,
      () => db.transaction((db) async {
        await db.delete('register');
        await db.delete('catalog_chunks');
      }),
    );
    expect(await loadCachedRegister(concurrent), isNull);
  });

  test(
    'no oculta un catálogo incompleto cuando no hubo actualización',
    () async {
      await db.transaction(migrateCatalogChunks);
      await db.delete('catalog_chunks', where: 'part = ?', whereArgs: [2]);
      await expectLater(loadCachedRegister(db), throwsFormatException);
    },
  );

  test(
    'recupera más de 6 MB sin filas sobredimensionadas ni pérdida de ventas',
    () async {
      await expectLater(db.query('register'), throwsStateError);
      expect(utf8.encode(large).length, greaterThan(6 * 1024 * 1024));
      await db.transaction(migrateCatalogChunks);
      final recovered = (await db.transaction(readCachedRegister))!;
      expect(recovered['catalog'], large);
      expect(recovered['profile'], profile);
      expect(db.largestRow, lessThan(catalogChunkBytes + 128));
      expect((await db.query('outbox')).single['uuid'], 'pending-sale');
      expect(
        (await db.query('active_orders')).single['payload'],
        '{"items":{"10":2}}',
      );
      expect((await db.query('register')).single['catalog'], isNot(large));
    },
  );
  test('una migración interrumpida conserva el catálogo anterior', () async {
    db.failChunkAfter = 3;
    await expectLater(db.transaction(migrateCatalogChunks), throwsStateError);
    expect(await readLegacyCatalog(db, 1), large);
    expect(
      await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE name = 'catalog_chunks'",
      ),
      isEmpty,
    );
    db.failChunkAfter = null;
    await db.transaction(migrateCatalogChunks);
    expect((await db.transaction(readCachedRegister))!['catalog'], large);
  });
  test('restaura la versión previa si falla una actualización', () async {
    await db.transaction(migrateCatalogChunks);
    final before = (await db.transaction(readCachedRegister))!;
    db.failChunkAfter = 2;
    await expectLater(
      db.transaction(
        (db) => writeCachedRegister(
          db,
          profile,
          jsonEncode({'products': [], 'large': large}),
        ),
      ),
      throwsStateError,
    );
    final recovered = (await db.transaction(readCachedRegister))!;
    expect(recovered['catalog'], large);
    expect(recovered['catalog_manifest'], before['catalog_manifest']);
  });
  test(
    'el segundo plano no sobrescribe un catálogo nuevo ni otra cuenta',
    () async {
      await db.transaction(migrateCatalogChunks);
      final old = (await db.transaction(readCachedRegister))!;
      const fresh = '{"config":7,"products":[],"name":"Actualizado"}';
      await db.transaction((db) => writeCachedRegister(db, profile, fresh));
      expect(
        await db.transaction((db) => updateCachedCatalog(db, old, '{}')),
        isFalse,
      );
      final current = (await db.transaction(readCachedRegister))!;
      expect(current['catalog'], fresh);
      expect(
        await db.transaction((db) => updateCachedCatalog(db, current, large)),
        isTrue,
      );
      expect((await db.transaction(readCachedRegister))!['catalog'], large);
      final previous = (await db.transaction(readCachedRegister))!;
      await db.transaction(
        (db) => writeCachedRegister(db, '{"uid":18}', fresh),
      );
      expect(
        await db.transaction((db) => updateCachedCatalog(db, previous, '{}')),
        isFalse,
      );
      expect(
        (await db.transaction(readCachedRegister))!['profile'],
        '{"uid":18}',
      );
    },
  );
  test('detecta bloques perdidos sin sustituirlos por datos vacíos', () async {
    await db.transaction(migrateCatalogChunks);
    await db.delete('catalog_chunks', where: 'part = ?', whereArgs: [1]);
    await expectLater(
      db.transaction(readCachedRegister),
      throwsFormatException,
    );
    expect((await db.query('outbox')).single['uuid'], 'pending-sale');
  });
}
