import 'dart:convert';
import 'dart:typed_data';

import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/data/database_retry.dart';
import 'package:flu_pos/data/catalog_images.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

const catalogChunkBytes = 64 * 1024;
const _partsPerBatch = 16;
const _storageFormat = 'catalog-chunks-v1';

String _manifest(int bytes) => jsonEncode({
  'storage': _storageFormat,
  'bytes': bytes,
  'revision': const Uuid().v4(),
});

Future<void> createCatalogChunks(DatabaseExecutor db) async {
  await db.execute(
    'CREATE TABLE catalog_chunks (register_id INTEGER NOT NULL, part INTEGER NOT NULL, payload BLOB NOT NULL, PRIMARY KEY (register_id, part))',
  );
  await createCatalogImages(db);
}

Future<void> migrateCatalogImages(DatabaseExecutor db) async {
  await createCatalogImages(db);
  final saved = await _readCatalog(db, await _registerMetadata(db));
  if (saved == null) return;
  await writeCachedRegister(
    db,
    saved['profile'] as String,
    saved['catalog'] as String,
  );
}

/// Runs inside the schema-upgrade transaction. The oversized value stays in SQL.
Future<void> migrateCatalogChunks(DatabaseExecutor db) async {
  await createCatalogChunks(db);
  final entries = await db.rawQuery(
    'SELECT id, length(CAST(catalog AS BLOB)) AS bytes FROM register',
  );
  for (final entry in entries) {
    final id = entry['id'] as int;
    final length = entry['bytes'] as int;
    for (var offset = 0; offset < length; offset += catalogChunkBytes) {
      await db.rawInsert(
        'INSERT INTO catalog_chunks (register_id, part, payload) '
        'SELECT id, ?, substr(CAST(catalog AS BLOB), ?, ?) FROM register WHERE id = ?',
        [offset ~/ catalogChunkBytes, offset + 1, catalogChunkBytes, id],
      );
    }
    await db.update(
      'register',
      {'catalog': _manifest(length)},
      where: 'id = ?',
      whereArgs: [id],
    );
  }
}

Future<Map<String, Object?>?> _registerMetadata(DatabaseExecutor db) async =>
    (await db.query(
      'register',
      columns: ['id', 'profile', 'catalog'],
    )).singleOrNull;

/// The caller supplies a transaction to keep metadata and chunks consistent.
Future<PosRecord?> readCachedRegister(
  DatabaseExecutor db, {
  bool includeImages = true,
}) async {
  final saved = await _readCatalog(db, await _registerMetadata(db));
  if (saved != null && includeImages) {
    saved['catalog'] = await hydrateCatalogImages(
      db,
      saved['catalog'] as String,
    );
  }
  return saved;
}

/// Read without BEGIN IMMEDIATE: readers must not compete for the writer lock.
/// Each committed cache has a unique manifest; checking it again rejects mixed
/// chunks from a concurrent refresh, logout, or change of account/register.
Future<PosRecord?> loadCachedRegister(
  DatabaseExecutor db, {
  bool includeImages = false,
}) => retryDatabaseBusy(() async {
  for (var attempt = 0; attempt < 10; attempt++) {
    final before = await _registerMetadata(db);
    PosRecord? saved;
    FormatException? failure;
    try {
      saved = await _readCatalog(db, before);
      if (saved != null && includeImages) {
        saved['catalog'] = await hydrateCatalogImages(
          db,
          saved['catalog'] as String,
        );
      }
    } on FormatException catch (error) {
      failure = error;
    }
    final after = await _registerMetadata(db);
    if (before?['id'] == after?['id'] &&
        before?['profile'] == after?['profile'] &&
        before?['catalog'] == after?['catalog']) {
      if (failure != null) throw failure;
      return saved;
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  throw const FormatException(
    'El catálogo sigue actualizándose. Vuelve a intentar abrir la aplicación.',
  );
});

Future<PosRecord?> _readCatalog(
  DatabaseExecutor db,
  Map<String, Object?>? saved,
) async {
  if (saved == null) return null;
  final marker = saved['catalog'] as String;
  final metadata = jsonDecode(marker);
  // Small legacy records also remain readable during older schema migrations.
  if (metadata is! Map || metadata['storage'] != _storageFormat) {
    return {...saved};
  }
  final length = metadata['bytes'];
  if (length is! int || length < 0) {
    throw const FormatException('El catálogo guardado está incompleto.');
  }
  final output = BytesBuilder(copy: false);
  var next = 0;
  while (output.length < length) {
    final parts = await db.query(
      'catalog_chunks',
      columns: ['part', 'payload'],
      where: 'register_id = ? AND part >= ?',
      whereArgs: [saved['id'], next],
      orderBy: 'part',
      limit: _partsPerBatch,
    );
    if (parts.isEmpty) {
      throw const FormatException('El catálogo guardado está incompleto.');
    }
    for (final part in parts) {
      final value = part['payload'];
      if (part['part'] != next ||
          value is! List<int> ||
          value.isEmpty ||
          value.length > catalogChunkBytes) {
        throw const FormatException('El catálogo guardado está incompleto.');
      }
      output.add(value);
      next++;
    }
  }
  if (output.length != length) {
    throw const FormatException('El catálogo guardado está incompleto.');
  }
  return {
    ...saved,
    'catalog_manifest': marker,
    'catalog': utf8.decode(output.takeBytes()),
  };
}

Future<void> _writeChunks(DatabaseExecutor db, int id, List<int> bytes) async {
  await db.delete('catalog_chunks', where: 'register_id = ?', whereArgs: [id]);
  for (var offset = 0; offset < bytes.length;) {
    final batch = db.batch();
    for (
      var count = 0;
      count < _partsPerBatch && offset < bytes.length;
      count++
    ) {
      final end = (offset + catalogChunkBytes).clamp(0, bytes.length).toInt();
      batch.insert('catalog_chunks', {
        'register_id': id,
        'part': offset ~/ catalogChunkBytes,
        'payload': Uint8List.fromList(bytes.sublist(offset, end)),
      });
      offset = end;
    }
    await batch.commit(noResult: true);
  }
}

Future<PosRecord> writeCachedRegister(
  DatabaseExecutor db,
  String profile,
  String catalog, {
  PreparedCatalog? prepared,
}) async {
  final ready = prepared ?? await prepareCatalogImages(catalog);
  final bytes = utf8.encode(jsonEncode(ready.data));
  await writeCatalogImages(db, ready);
  await db.insert('register', {
    'id': 1,
    'profile': profile,
    'catalog': _manifest(bytes.length),
  }, conflictAlgorithm: ConflictAlgorithm.replace);
  await _writeChunks(db, 1, bytes);
  return ready.data;
}

/// Reject a stale background refresh before touching any foreground chunks.
Future<bool> updateCachedCatalog(
  DatabaseExecutor db,
  PosRecord saved,
  String catalog, {
  PreparedCatalog? prepared,
}) async {
  final ready = prepared ?? await prepareCatalogImages(catalog);
  final bytes = utf8.encode(jsonEncode(ready.data));
  final changed = await db.update(
    'register',
    {'catalog': _manifest(bytes.length)},
    where: 'id = ? AND profile = ? AND catalog = ?',
    whereArgs: [
      saved['id'],
      saved['profile'],
      saved['catalog_manifest'] ?? saved['catalog'],
    ],
  );
  if (changed == 0) return false;
  await writeCatalogImages(db, ready);
  await _writeChunks(db, saved['id'] as int, bytes);
  return true;
}

/// Reads an old, large JSON value without placing the whole row in CursorWindow.
Future<String> readLegacyCatalog(DatabaseExecutor db, int id) async {
  final length =
      (await db.rawQuery(
            'SELECT length(CAST(catalog AS BLOB)) AS bytes FROM register WHERE id = ?',
            [id],
          )).single['bytes']
          as int;
  final bytes = BytesBuilder(copy: false);
  for (var offset = 0; offset < length; offset += catalogChunkBytes) {
    final part =
        (await db.rawQuery(
              'SELECT substr(CAST(catalog AS BLOB), ?, ?) AS payload FROM register WHERE id = ?',
              [offset + 1, catalogChunkBytes, id],
            )).single['payload']
            as List<int>;
    bytes.add(part);
  }
  return utf8.decode(bytes.takeBytes());
}
