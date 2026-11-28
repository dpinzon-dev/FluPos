import 'package:flutter_test/flutter_test.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/domain/product_search.dart';

void main() {
  final products = <PosRecord>[
    {
      'id': 1,
      'display_name': 'Almidón agrio 500 g',
      'default_code': 'REF-1',
      'barcode': '77000000001',
    },
    {'id': 2, 'display_name': 'Queso campesino 500 g'},
    {'id': 3, 'display_name': 'Queso campesino 250 g'},
    {'id': 4, 'display_name': 'Arroz blanco 500 g'},
    {'id': 5, 'display_name': 'Café molido 250 g'},
    {'id': 6, 'display_name': 'Piña fresca'},
    {'id': 7, 'display_name': 'Queso', 'is_favorite': false},
    {'id': 8, 'display_name': 'Queso favorito', 'is_favorite': true},
  ];
  late ProductSearchIndex index;
  setUp(() => index = ProductSearchIndex(products));
  List<Object?> found(String query) =>
      index.search(query).products.map((p) => p['id']).toList();

  test(
    'ignora tildes, mayúsculas y espacios, incluido Unicode descompuesto',
    () {
      expect(found(' ALMIDON   AGRIO '), [1]);
      expect(found('cafe\u0301'), [5]);
      expect(found('piña'), [6]);
      expect(products.first['display_name'], 'Almidón agrio 500 g');
    },
  );
  test('permite palabras omitidas, distinto orden y prefijos', () {
    expect(found('500 campesino'), [2]);
    expect(found('mol cafe'), [5]);
    expect(found('queso 250'), [3]);
  });
  test(
    'prioriza el nombre exacto antes de favoritos y coincidencias parciales',
    () {
      expect(found('queso').first, 7);
      expect(found('queso')[1], 8);
    },
  );
  test('sugiere un solo error y marca explícitamente la aproximación', () {
    final result = index.search('aroz');
    expect(result.products.single['id'], 4);
    expect(result.approximate, isTrue);
    expect(index.search('arro').approximate, isFalse);
    expect(index.search('zzzz').products, isEmpty);
    expect(index.search('qso').products, isEmpty);
  });
  test('no confunde tamaños, códigos o dos errores en una consulta', () {
    expect(found('quesoo 250'), [3]);
    expect(found('queso 5000'), isEmpty);
    expect(found('aroz 250'), isEmpty);
    expect(found('aroz blanxo'), isEmpty);
    expect(found('REF-1'), [1]);
    expect(found('REF-11'), isEmpty);
    expect(found('77000000001'), [1]);
    expect(found('77000000002'), isEmpty);
  });
  test(
    'una coincidencia normal evita mostrar sugerencias y respeta la categoría',
    () {
      final extra = [
        ...products,
        {'id': 9, 'display_name': 'Aroz tostado'},
      ];
      final search = ProductSearchIndex(extra);
      expect(search.search('aroz').products.single['id'], 9);
      final scoped = search.search('aroz', accepts: (p) => p['id'] == 4);
      expect(scoped.products.single['id'], 4);
      expect(scoped.approximate, isTrue);
    },
  );
  test('no pierde precisión con números grandes y limita las sugerencias', () {
    final search = ProductSearchIndex([
      {'id': 1, 'display_name': 'Producto 123456789012345678'},
      {'id': 2, 'display_name': 'Producto 123456789012345679'},
      for (var i = 3; i < 30; i++)
        {'id': i, 'display_name': 'Arroz variedad $i'},
    ]);
    expect(
      search.search('producto 123456789012345678').products.single['id'],
      1,
    );
    expect(search.search('aroz').products, hasLength(6));
  });
  test('no interpreta una unidad corta como prefijo de otra presentación', () {
    final search = ProductSearchIndex([
      {'id': 1, 'display_name': 'Queso 500 gramos'},
      {'id': 2, 'display_name': 'Queso grande 500 unidades'},
      {'id': 3, 'display_name': 'Queso 500 kg'},
    ]);
    expect(search.search('queso 500g').products.single['id'], 1);
    expect(search.search('queso 500kg').products.single['id'], 3);
    expect(search.search('queso 500ml').products, isEmpty);
  });
  test('reutiliza el índice mientras no cambie la lista de productos', () {
    final catalog = Catalog({'products': products});
    final first = ProductSearchIndex.forCatalog(catalog);
    expect(
      identical(first, ProductSearchIndex.forCatalog(catalog.withPricelist(4))),
      isTrue,
    );
    final refreshed = Catalog({
      'products': [
        ...products,
        {'id': 9, 'display_name': 'Nuevo'},
      ],
    });
    expect(
      ProductSearchIndex.forCatalog(
        refreshed,
      ).search('nuevo').products.single['id'],
      9,
    );
  });
}
