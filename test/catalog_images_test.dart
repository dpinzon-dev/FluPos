import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:sqflite/sqflite.dart';
import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/data/catalog_cache.dart';
import 'package:flu_pos/data/catalog_images.dart';
import 'package:flu_pos/data/catalog_image_loader.dart';
import 'package:flu_pos/presentation/catalog/cached_product_image.dart';
import 'package:flu_pos/presentation/catalog/product_tile_assets.dart';
import 'package:flu_pos/presentation/sale_page.dart';
import 'support/native_sqlite.dart';

class _CategoryRegister extends Register {
  _CategoryRegister(PosRecord data, CatalogImageLoader loader) {
    catalog = Catalog(data);
    catalogImages = loader;
    showCategoryImages = true;
  }

  void imagesEnabled(bool value) {
    showCategoryImages = value;
    notifyListeners();
  }
}

class _ReadSpy implements DatabaseExecutor {
  _ReadSpy(this.db, {this.delay = Duration.zero, this.gates = const {}});
  final NativeSqlite db;
  final Duration delay;
  final Map<String, Completer<void>> gates;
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
      if (gates[key] case final gate?) await gate.future;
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
  Future<String> png(int color) async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(ui.Color(color), ui.BlendMode.src);
    final picture = recorder.endRecording();
    final image = await picture.toImage(2, 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    return base64Encode(bytes!.buffer.asUint8List());
  }

  PosRecord categoryCatalog(List<String> images) => {
    'config': 1,
    'session': 2,
    'company': 1,
    'name': 'Caja',
    'currency': 'COP',
    'decimals': 0,
    'precision': 1,
    'products': [],
    'customers': [],
    'rules': [],
    'methods': [],
    'categories': [
      {'id': 1, 'name': 'Carnes', 'parent_id': false, 'image_128': images[0]},
      {'id': 2, 'name': 'Sin imagen', 'parent_id': false, 'image_128': false},
      {'id': 3, 'name': 'Imagen vacía', 'parent_id': false, 'image_128': ''},
      {
        'id': 4,
        'name': 'Cerdo',
        'parent_id': [1, 'Carnes'],
        'image_128': images[1],
      },
      {
        'id': 5,
        'name': 'Jamón',
        'parent_id': [4, 'Cerdo'],
        'image_128': images[2],
      },
    ],
  };

  Widget categoryApp(Register register) => ListenableBuilder(
    listenable: register,
    builder: (context, _) => MaterialApp(
      locale: const Locale('es'),
      supportedLocales: const [Locale('es')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: SalePage(register: register),
    ),
  );

  Finder chip(String name) => find.widgetWithText(ChoiceChip, name);
  Finder chipImage(String name) =>
      find.descendant(of: chip(name), matching: find.byType(Image));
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

  test(
    'termina todos los iconos antes de iniciar fotos y promueve solicitudes compartidas',
    () async {
      final light = await save([
        for (var i = 0; i < 4; i++) base64Encode(utf8.encode('image-$i')),
      ]);
      final keys = [
        for (final row in light['products'] as List)
          catalogImageKey(row['image_128'])!,
      ];
      final firstIcon = Completer<void>(), secondIcon = Completer<void>();
      final spy = _ReadSpy(
        db,
        gates: {keys[0]: firstIcon, keys[1]: secondIcon},
      );
      final loader = CatalogImageLoader(spy);
      final shared = loader.load(keys[0]); // Initially requested as a product.
      final product = loader.load(keys[2]);
      final promoted = loader.load(keys[0], priority: true);
      final otherIcon = loader.load(keys[1], priority: true);
      expect(identical(shared, promoted), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(spy.reads.keys.toList(), [keys[0], keys[1]]);
      firstIcon.complete();
      expect(await promoted, utf8.encode('image-0'));
      await Future<void>.delayed(Duration.zero);
      expect(
        spy.reads.containsKey(keys[2]),
        isFalse,
        reason: 'La última categoría sigue pendiente.',
      );
      secondIcon.complete();
      await Future.wait([otherIcon, product]);
      expect(spy.reads.keys.toList(), [keys[0], keys[1], keys[2]]);
      expect(spy.reads[keys[0]], 1);
      expect(spy.maximum, lessThanOrEqualTo(2));
      loader.clear();
    },
  );

  test(
    'un icono nuevo adelanta fotos pendientes y puede compartir una lectura activa',
    () async {
      final light = await save([
        for (var i = 0; i < 4; i++) base64Encode(utf8.encode('image-$i')),
      ]);
      final keys = [
        for (final row in light['products'] as List)
          catalogImageKey(row['image_128'])!,
      ];
      final gates = {for (final key in keys) key: Completer<void>()};
      final spy = _ReadSpy(db, gates: gates);
      final loader = CatalogImageLoader(spy);
      final first = loader.load(keys[0]);
      final second = loader.load(keys[1]);
      await Future<void>.delayed(Duration.zero);
      expect(spy.reads.length, 2);
      final waiting = loader.load(keys[2]);
      expect(identical(first, loader.load(keys[0], priority: true)), isTrue);
      final icon = loader.load(keys[3], priority: true);
      gates[keys[1]]!.complete();
      await second;
      await Future<void>.delayed(Duration.zero);
      expect(spy.reads.containsKey(keys[3]), isTrue);
      expect(spy.reads.containsKey(keys[2]), isFalse);
      gates[keys[3]]!.complete();
      await icon;
      await Future<void>.delayed(Duration.zero);
      expect(
        spy.reads.containsKey(keys[2]),
        isFalse,
        reason: 'La foto compartida con una categoría aún no termina.',
      );
      gates[keys[0]]!.complete();
      await first;
      await Future<void>.delayed(Duration.zero);
      expect(spy.reads.containsKey(keys[2]), isTrue);
      gates[keys[2]]!.complete();
      await waiting;
      expect(spy.reads[keys[0]], 1);
      expect(spy.maximum, lessThanOrEqualTo(2));
      loader.clear();
    },
  );

  test(
    'las fotos no expulsan iconos aunque haya más de 32 categorías',
    () async {
      final light = await save([
        for (var i = 0; i < 110; i++) base64Encode(utf8.encode('image-$i')),
      ]);
      final keys = [
        for (final row in light['products'] as List)
          catalogImageKey(row['image_128'])!,
      ];
      final spy = _ReadSpy(db);
      final loader = CatalogImageLoader(spy);
      final icons = [
        for (final key in keys.take(40)) loader.load(key, priority: true),
      ];
      final products = keys.skip(40).map(loader.load).toList();
      final results = await Future.wait(icons);
      await Future.wait(products);
      expect(results.whereType<Uint8List>(), hasLength(40));
      expect(spy.reads.keys.take(40).toList(), keys.take(40).toList());
      expect(spy.maximum, lessThanOrEqualTo(2));
      loader.clear();
    },
  );

  test(
    'limpiar la caché descarta iconos activos sin dejar bloqueadas las fotos nuevas',
    () async {
      final light = await save([
        base64Encode([1]),
        base64Encode([2]),
      ]);
      final keys = [
        for (final row in light['products'] as List)
          catalogImageKey(row['image_128'])!,
      ];
      final gate = Completer<void>();
      final spy = _ReadSpy(db, gates: {keys[0]: gate});
      final loader = CatalogImageLoader(spy);
      final old = loader.load(keys[0], priority: true);
      await Future<void>.delayed(Duration.zero);
      loader.clear();
      final fresh = loader.load(keys[1]);
      gate.complete();
      expect(await old, isNull);
      expect(await fresh, [2]);
      loader.clear();
      expect(await loader.load('missing-icon', priority: true), isNull);
      expect(await loader.load(keys[1]), [2]);
      loader.clear();
    },
  );

  testWidgets(
    'la pantalla solicita el icono antes de la fotografía del producto',
    (tester) async {
      final light = await tester.runAsync(() async {
        final images = await Future.wait([
          png(0xffff0000),
          png(0xff00ff00),
          png(0xff0000ff),
        ]);
        final data = categoryCatalog(images);
        data['products'] = [
          {
            'id': 99,
            'display_name': 'Producto',
            'pos_categ_ids': [1],
            'image_128': images[1],
          },
        ];
        return db.transaction(
          (txn) => writeCachedRegister(txn, '{"uid":17}', jsonEncode(data)),
        );
      });
      final iconKey = catalogImageKey(light!['categories'][0]['image_128'])!;
      final photoKey = catalogImageKey(light['products'][0]['image_128'])!;
      final iconGate = Completer<void>(), photoGate = Completer<void>();
      final spy = _ReadSpy(db, gates: {iconKey: iconGate, photoKey: photoGate});
      final register = _CategoryRegister(light, CatalogImageLoader(spy));
      addTearDown(register.dispose);
      await tester.pumpWidget(categoryApp(register));
      await tester.pumpAndSettle();
      expect(spy.reads.keys.toList(), [iconKey]);
      expect(
        find.text('Producto'),
        findsOneWidget,
        reason: 'El catálogo se puede usar sin esperar las imágenes.',
      );
      iconGate.complete();
      await tester.pumpAndSettle();
      expect(chipImage('Carnes'), findsOneWidget);
      expect(spy.reads.keys.toList(), [iconKey, photoKey]);
      expect(find.byType(Image), findsOneWidget);
      photoGate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNWidgets(2));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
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

  testWidgets(
    'categorías y subcategorías muestran sus iconos locales tras reabrir',
    (tester) async {
      final light = await tester.runAsync(() async {
        final images = await Future.wait([
          png(0xffff0000),
          png(0xff00ff00),
          png(0xff0000ff),
        ]);
        return db.transaction(
          (txn) => writeCachedRegister(
            txn,
            '{"uid":17}',
            jsonEncode(categoryCatalog(images)),
          ),
        );
      });
      final categories = light!['categories'] as List;
      final spy = _ReadSpy(db);
      final register = _CategoryRegister(light, CatalogImageLoader(spy));
      addTearDown(register.dispose);
      expect(spy.reads, isEmpty);
      await tester.pumpWidget(categoryApp(register));
      await tester.pumpAndSettle();
      expect(chipImage('Carnes'), findsOneWidget);
      expect(tester.widget<ChoiceChip>(chip('Sin imagen')).avatar, isNull);
      expect(tester.widget<ChoiceChip>(chip('Imagen vacía')).avatar, isNull);
      expect(spy.reads.keys, [catalogImageKey(categories[0]['image_128'])]);
      await tester.tap(chip('Carnes'));
      await tester.pumpAndSettle();
      expect(chipImage('Cerdo'), findsOneWidget);
      expect(chip('Jamón'), findsNothing);
      await tester.tap(chip('Cerdo'));
      await tester.pumpAndSettle();
      expect(chipImage('Jamón'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      final saved = await loadCachedRegister(db);
      final restored = _CategoryRegister(
        jsonDecode(saved!['catalog'] as String) as PosRecord,
        CatalogImageLoader(db),
      );
      addTearDown(restored.dispose);
      await tester.pumpWidget(categoryApp(restored));
      await tester.pumpAndSettle();
      expect(chipImage('Carnes'), findsOneWidget);
      restored.imagesEnabled(false);
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(chip('Carnes')).avatar, isNull);
      expect(find.byType(Image), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('los iconos originales siguen funcionando y respetan el ajuste', (
    tester,
  ) async {
    final image = await tester.runAsync(() => png(0xffffff00));
    final spy = _ReadSpy(db);
    final register = _CategoryRegister(
      categoryCatalog([image!, image, image]),
      CatalogImageLoader(spy),
    );
    addTearDown(register.dispose);
    register.showCategoryImages = false;
    await tester.pumpWidget(categoryApp(register));
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(chip('Carnes')).avatar, isNull);
    register.imagesEnabled(true);
    await tester.pumpAndSettle();
    expect(chipImage('Carnes'), findsOneWidget);
    expect(spy.reads, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
