import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:flu_pos/data/catalog_image_loader.dart';
import 'package:flu_pos/data/catalog_images.dart';
import 'package:flu_pos/presentation/catalog/cached_product_image.dart';
import 'package:flu_pos/presentation/catalog/product_tile_assets.dart';

class _UnusedDatabase implements DatabaseExecutor {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('No database read expected');
}

class _DelayedImages extends CatalogImageLoader {
  _DelayedImages() : super(_UnusedDatabase());
  final gates = <String, Completer<Uint8List?>>{};
  var reads = 0;
  @override
  Future<Uint8List?> load(String key, {bool priority = false}) {
    reads++;
    return gates.putIfAbsent(key, Completer<Uint8List?>.new).future;
  }
}

void main() {
  test('server color wins and fallback colors are repeatable and varied', () {
    expect(
      productPlaceholderColor('Queso', productId: 10, colorHex: '#aB12Ef'),
      const Color(0xFFAB12EF),
    );
    final first = productPlaceholderColor('Queso', productId: 10);
    expect(productPlaceholderColor('Renamed', productId: 10), first);
    for (final invalid in [null, false, '', '#xyzxyz', '#123', 'red']) {
      expect(
        productPlaceholderColor('Queso', productId: 10, colorHex: invalid),
        first,
      );
    }
    expect(
      List.generate(
        32,
        (id) => productPlaceholderColor('Product', productId: id),
      ).toSet().length,
      greaterThan(4),
    );
    expect(
      productPlaceholderColor('Queso'),
      productPlaceholderColor(' QUESO '),
    );
  });

  for (final background in ['#000000', '#FFFFFF']) {
    testWidgets('text remains readable on $background', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 64,
              height: 64,
              child: ProductImagePlaceholder(
                name: 'Nombre largo de un producto',
                colorHex: background,
              ),
            ),
          ),
        ),
      );
      final rich = tester.widget<RichText>(
        find.descendant(
          of: find.byType(ProductImagePlaceholder),
          matching: find.byType(RichText),
        ),
      );
      expect(
        (rich.text as TextSpan).style!.color,
        background == '#000000' ? Colors.white : Colors.black,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('name and color are usable before loading and become the photo', (
    tester,
  ) async {
    final loader = _DelayedImages();
    var taps = 0;
    Widget page({Object? image = const {imageReferenceField: 'photo'}}) =>
        MaterialApp(
          home: CatalogImageScope(
            loader: loader,
            child: Scaffold(
              body: SizedBox(
                width: 180,
                height: 260,
                child: ProductTile(
                  name: 'Queso',
                  productId: 10,
                  colorHex: '#334455',
                  image: image,
                  price: r'$ 1.000',
                  stock: '3',
                  cartQuantity: null,
                  weighted: false,
                  onTap: () => taps++,
                ),
              ),
            ),
          ),
        );
    await tester.pumpWidget(page());
    final placeholder = find.byType(ProductImagePlaceholder);
    expect(placeholder, findsOneWidget);
    expect(
      tester
          .widget<ColoredBox>(
            find.descendant(of: placeholder, matching: find.byType(ColoredBox)),
          )
          .color,
      const Color(0xFF334455),
    );
    expect(loader.reads, 1);
    await tester.tap(find.byType(ProductTile));
    expect(taps, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(placeholder, findsOneWidget);
    final pixels = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGMAAQAABQAB'
      'DQottAAAAABJRU5ErkJggg==',
    );
    loader.gates['photo']!.complete(pixels);
    for (var i = 0; i < 30 && placeholder.evaluate().isNotEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(placeholder, findsNothing);
    expect(find.byType(RawImage), findsOneWidget);
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
    expect(loader.reads, 1);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(page(image: false));
    expect(placeholder, findsOneWidget);
    expect(loader.reads, 1);
    await tester.pumpWidget(page(image: '%%%'));
    expect(placeholder, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed offline photos retain a named placeholder', (
    tester,
  ) async {
    final loader = _DelayedImages();
    await tester.pumpWidget(
      MaterialApp(
        home: CatalogImageScope(
          loader: loader,
          child: SizedBox(
            width: 180,
            height: 240,
            child: productImage(
              {imageReferenceField: 'missing'},
              name: 'Sin fotografía',
              productId: 9,
            ),
          ),
        ),
      ),
    );
    expect(find.byType(ProductImagePlaceholder), findsOneWidget);
    loader.gates['missing']!.complete(null);
    await tester.pumpAndSettle();
    expect(find.byType(ProductImagePlaceholder), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
