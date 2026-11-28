import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import 'package:flu_pos/domain/pos.dart';

const imageReferenceField = '__flupos_image';
const imageChunkBytes = 64 * 1024;

String? catalogImageKey(Object? value) =>
    value is Map && value[imageReferenceField] is String
    ? value[imageReferenceField] as String
    : null;

class PreparedCatalog {
  PreparedCatalog(this.data, this.images);
  final PosRecord data;
  final Map<String, String> images;
}

Future<PreparedCatalog> prepareCatalogImages(String json) =>
    json.length < 256 * 1024
    ? Future.value(_prepare(json))
    : Isolate.run(() => _prepare(json));

PreparedCatalog _prepare(String json) {
  final data = jsonDecode(json) as PosRecord;
  final images = <String, String>{};
  for (final collection in ['products', 'categories']) {
    for (final row in (data[collection] as List? ?? []).cast<PosRecord>()) {
      final value = row['image_128'];
      if (value is String && value.isNotEmpty) {
        // Content IDs stay valid across refreshes, accounts, and POS sessions.
        final key = const Uuid().v5(Namespace.url.value, 'flupos-image:$value');
        images[key] = value;
        row['image_128'] = {imageReferenceField: key};
      }
    }
  }
  return PreparedCatalog(data, images);
}

Future<void> createCatalogImages(DatabaseExecutor db) async {
  await db.execute(
    'CREATE TABLE IF NOT EXISTS catalog_image_meta (image_key TEXT PRIMARY KEY, bytes INTEGER NOT NULL)',
  );
  await db.execute(
    'CREATE TABLE IF NOT EXISTS catalog_image_chunks (image_key TEXT NOT NULL, part INTEGER NOT NULL, payload BLOB NOT NULL, PRIMARY KEY(image_key, part))',
  );
}

Future<void> writeCatalogImages(
  DatabaseExecutor db,
  PreparedCatalog prepared,
) async {
  final existing = (await db.query(
    'catalog_image_meta',
    columns: ['image_key'],
  )).map((r) => r['image_key'] as String).toSet();
  var batch = db.batch();
  var operations = 0;
  for (final image in prepared.images.entries) {
    if (existing.contains(image.key)) continue;
    final bytes = utf8.encode(image.value);
    batch.insert('catalog_image_meta', {
      'image_key': image.key,
      'bytes': bytes.length,
    });
    operations++;
    for (var offset = 0; offset < bytes.length; offset += imageChunkBytes) {
      batch.insert('catalog_image_chunks', {
        'image_key': image.key,
        'part': offset ~/ imageChunkBytes,
        'payload': Uint8List.fromList(
          bytes.sublist(
            offset,
            (offset + imageChunkBytes).clamp(0, bytes.length),
          ),
        ),
      });
      if (++operations >= 16) {
        await batch.commit(noResult: true);
        batch = db.batch();
        operations = 0;
      }
    }
  }
  final referenced = <String>{};
  for (final collection in ['products', 'categories']) {
    for (final row
        in (prepared.data[collection] as List? ?? []).cast<PosRecord>()) {
      final key = catalogImageKey(row['image_128']);
      if (key != null) referenced.add(key);
    }
  }
  for (final obsolete in existing.difference(referenced)) {
    batch.delete(
      'catalog_image_chunks',
      where: 'image_key = ?',
      whereArgs: [obsolete],
    );
    batch.delete(
      'catalog_image_meta',
      where: 'image_key = ?',
      whereArgs: [obsolete],
    );
    operations += 2;
    if (operations >= 16) {
      await batch.commit(noResult: true);
      batch = db.batch();
      operations = 0;
    }
  }
  if (operations > 0) await batch.commit(noResult: true);
}

Future<String?> readCatalogImage(DatabaseExecutor db, String key) async {
  final meta = (await db.query(
    'catalog_image_meta',
    columns: ['bytes'],
    where: 'image_key = ?',
    whereArgs: [key],
    limit: 1,
  )).singleOrNull;
  if (meta == null) return null;
  final length = meta['bytes'] as int;
  final bytes = BytesBuilder(copy: false);
  var next = 0;
  while (bytes.length < length) {
    final parts = await db.query(
      'catalog_image_chunks',
      columns: ['part', 'payload'],
      where: 'image_key = ? AND part >= ?',
      whereArgs: [key, next],
      orderBy: 'part',
      limit: 16,
    );
    if (parts.isEmpty) throw const FormatException('Imagen local incompleta.');
    for (final part in parts) {
      final value = part['payload'];
      if (part['part'] != next ||
          value is! List<int> ||
          value.isEmpty ||
          value.length > imageChunkBytes) {
        throw const FormatException('Imagen local incompleta.');
      }
      bytes.add(value);
      next++;
    }
  }
  if (bytes.length != length) {
    throw const FormatException('Imagen local incompleta.');
  }
  return utf8.decode(bytes.takeBytes());
}

Future<String> hydrateCatalogImages(DatabaseExecutor db, String json) async {
  if (!json.contains('"$imageReferenceField"')) return json;
  final data = jsonDecode(json) as PosRecord;
  final loaded = <String, String>{};
  for (final collection in ['products', 'categories']) {
    for (final row in (data[collection] as List? ?? []).cast<PosRecord>()) {
      final key = catalogImageKey(row['image_128']);
      if (key == null) continue;
      final value = loaded[key] ?? await readCatalogImage(db, key);
      if (value == null) {
        throw const FormatException('Imagen local incompleta.');
      }
      loaded[key] = value;
      row['image_128'] = value;
    }
  }
  return jsonEncode(data);
}
