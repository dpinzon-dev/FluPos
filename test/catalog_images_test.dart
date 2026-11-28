import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:flu_pos/data/catalog_cache.dart';
import 'package:flu_pos/data/catalog_images.dart';
import 'package:flu_pos/data/catalog_image_loader.dart';
import 'package:flu_pos/presentation/catalog/cached_product_image.dart';
import 'package:flu_pos/presentation/catalog/product_tile_assets.dart';
import 'support/native_sqlite.dart';

class _ReadSpy implements DatabaseExecutor {
  _ReadSpy(this.db, {this.delay = Duration.zero});
  final NativeSqlite db;
  final Duration delay;
  final reads = <String, int>{};
  var active = 0, maximum = 0;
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
    if (table == 'catalog_image_meta') {
      final key = whereArgs!.first as String;
      reads[key] = (reads[key] ?? 0) + 1;
      active++;
      if (active > maximum) maximum = active;
      if (delay != Duration.zero) await Future<void>.delayed(delay);
      active--;
    }
    return db.query(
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
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late NativeSqlite db;
  setUp(() async {
    db = NativeSqlite();
    await db.execute(
      'CREATE TABLE register (id INTEGER PRIMARY KEY, profile TEXT, catalog TEXT)',
    );
    await createCatalogChunks(db);
  });
  tearDown(() => db.close());
  Future<Map<String, dynamic>> save(List<String> images) => db.transaction(
    (txn) => writeCachedRegister(
      txn,
      '{"uid":17}',
      jsonEncode({
        'config': 7,
        'products': [
          for (var i = 0; i < images.length; i++)
            {
              'id': i,
              'display_name': 'Producto $i',
              'lst_price': 1250,
              'image_128': images[i],
            },
        ],
      }),
    ),
  );

  test(
    'migra un catálogo grande y conserva imágenes, precios, carritos y pendientes',
    () async {
      await db.execute('CREATE TABLE outbox (uuid TEXT, payload TEXT)');
      await db.execute('CREATE TABLE active_orders (payload TEXT)');
      await db.insert('outbox', {
        'uuid': 'pending',
        'payload': '{"amount_total":1250}',
      });
      await db.insert('active_orders', {'payload': '{"items":{"1":2}}'});
      final original = jsonEncode({
        'products': [
          for (var i = 0; i < 20; i++)
            {'id': i, 'lst_price': 1250, 'image_128': '${'A' * 140000}$i'},
        ],
      });
      final bytes = utf8.encode(original);
      await db.insert('register', {
        'id': 1,
        'profile': '{"uid":17}',
        'catalog': jsonEncode({
          'storage': 'catalog-chunks-v1',
          'bytes': bytes.length,
          'revision': 'legacy',
        }),
      });
      for (var offset = 0; offset < bytes.length; offset += catalogChunkBytes) {
        await db.insert('catalog_chunks', {
          'register_id': 1,
          'part': offset ~/ catalogChunkBytes,
          'payload': Uint8List.fromList(
            bytes.sublist(
              offset,
              (offset + catalogChunkBytes).clamp(0, bytes.length),
            ),
          ),
        });
      }
      await db.transaction(migrateCatalogImages);
      final spy = _ReadSpy(db);
      final light = (await loadCachedRegister(spy))!['catalog'] as String;
      expect(light.length, lessThan(original.length ~/ 20));
      expect(spy.reads, isEmpty, reason: 'El arranque no lee fotografías.');
      final product = (jsonDecode(light)['products'] as List).first;
      expect(product['lst_price'], 1250);
      expect(
        await readCatalogImage(db, catalogImageKey(product['image_128'])!),
        '${'A' * 140000}0',
      );
      expect((await db.transaction(readCachedRegister))!['catalog'], original);
      expect((await db.query('outbox')).single['uuid'], 'pending');
      expect(
        (await db.query('active_orders')).single['payload'],
        '{"items":{"1":2}}',
      );
      expect(db.largestRow, lessThan(imageChunkBytes + 256));
    },
  );

  test('una escritura interrumpida restaura fotos y catálogo juntos', () async {
    await save(['old-image']);
    final before = (await db.transaction(readCachedRegister))!['catalog'];
    db.failImageAfter = 1;
    await expectLater(save(['B' * 180000]), throwsStateError);
    db.failImageAfter = null;
    expect((await db.transaction(readCachedRegister))!['catalog'], before);
  });

  test(
    'actualiza fotos, elimina las retiradas y rechaza una escritura de fondo obsoleta',
    () async {
      final first = await save(['image-one', 'image-two']);
      final old = (await loadCachedRegister(db))!;
      final oldKey = catalogImageKey(first['products'][0]['image_128'])!;
      await save(['image-three']);
      expect(await readCatalogImage(db, oldKey), isNull);
      expect(
        await db.transaction(
          (txn) => updateCachedCatalog(txn, old, '{"products":[]}'),
        ),
        isFalse,
      );
      final full = jsonDecode(
        (await db.transaction(readCachedRegister))!['catalog'] as String,
      );
      expect(full['products'].single['image_128'], 'image-three');
      expect(await db.query('catalog_image_meta'), hasLength(1));
    },
  );

  test(
    'coalesce lecturas, limita caché y cancela resultados al cerrar sesión',
    () async {
      final light = await save([
        for (var i = 0; i < 70; i++) base64Encode(utf8.encode('picture-$i')),
      ]);
      final keys = [
        for (final row in light['products'] as List)
          catalogImageKey(row['image_128'])!,
      ];
      final spy = _ReadSpy(db, delay: const Duration(milliseconds: 1));
      final loader = CatalogImageLoader(spy);
      final first = loader.load(keys.first);
      expect(identical(first, loader.load(keys.first)), isTrue);
      expect(await first, utf8.encode('picture-0'));
      expect(spy.reads[keys.first], 1);
      for (final key in keys.skip(1)) {
        await loader.load(key);
      }
      await loader.load(keys.first);
      expect(
        spy.reads[keys.first],
        2,
        reason: 'La caché no retiene todas las imágenes.',
      );
      loader.clear();
      final pending = loader.load(keys.first);
      loader.clear();
      expect(await pending, isNull);
    },
  );

  test(
    'prioriza solicitudes recientes y mantiene solo dos lecturas simultáneas',
    () async {
      final light = await save([
        for (var i = 0; i < 70; i++) base64Encode(utf8.encode('picture-$i')),
      ]);
      final keys = [
        for (final row in light['products'] as List)
          catalogImageKey(row['image_128'])!,
      ];
      final spy = _ReadSpy(db, delay: const Duration(milliseconds: 3));
      final loader = CatalogImageLoader(spy);
      final results = await Future.wait(keys.map(loader.load));
      expect(spy.maximum, lessThanOrEqualTo(2));
      expect(results.whereType<Uint8List>().length, lessThanOrEqualTo(34));
      expect(results.last, utf8.encode('picture-69'));
      loader.clear();
    },
  );

  testWidgets(
    'solo solicita fotos de filas visibles y las dibuja desde la caché offline',
    (tester) async {
      final light = await tester.runAsync(() async {
        final images = <String>[];
        for (var i = 0; i < 16; i++) {
          final recorder = ui.PictureRecorder();
          ui.Canvas(
            recorder,
          ).drawColor(ui.Color(0xff000000 | (i * 10000)), ui.BlendMode.src);
          final image = await recorder.endRecording().toImage(2, 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          images.add(base64Encode(bytes!.buffer.asUint8List()));
          image.dispose();
        }
        return save(images);
      });
      final products = light!['products'] as List;
      final spy = _ReadSpy(db);
      final loader = CatalogImageLoader(spy);
      expect(spy.reads, isEmpty);
      await tester.pumpWidget(
        CatalogImageScope(
          loader: loader,
          child: MaterialApp(
            home: Scaffold(
              body: ListView.builder(
                itemCount: products.length,
                itemBuilder: (_, i) => SizedBox(
                  height: 200,
                  child: productImage(products[i]['image_128']),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(spy.reads.length, greaterThan(0));
      expect(spy.reads.length, lessThan(products.length));
      expect(
        spy.reads.containsKey(catalogImageKey(products.last['image_128'])),
        isFalse,
      );
      expect(find.byType(Image), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      loader.clear();
    },
  );
}
