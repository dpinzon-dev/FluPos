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
  List<String> suggested(String query) =>
      index.search(query).suggestions.map((s) => s.query).toList();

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
  test('separa las sugerencias de los productos encontrados normalmente', () {
    final result = index.search('aroz');
    expect(result.products, isEmpty);
    expect(suggested('aroz'), ['arroz']);
    expect(result.suggestions.single.label, 'Arroz');
    expect(found(result.suggestions.single.query), [4]);
    expect(index.search('arro').suggestions, isEmpty);
    expect(index.search('zzzz').products, isEmpty);
    expect(suggested('zzzz'), isEmpty);
    expect(suggested('qso'), isEmpty);
  });
  test('no confunde tamaños, códigos o dos errores en una consulta', () {
    expect(suggested('quesoo 250'), ['queso 250']);
    expect(found(suggested('quesoo 250').single), [3]);
    expect(found('queso 5000'), isEmpty);
    expect(suggested('quesoo 5000'), isEmpty);
    expect(suggested('aroz 250'), isEmpty);
    expect(suggested('aroz blanxo'), isEmpty);
    expect(found('REF-1'), [1]);
    expect(found('REF-11'), isEmpty);
    expect(suggested('REF-11'), isEmpty);
    expect(found('77000000001'), [1]);
    expect(found('77000000002'), isEmpty);
    expect(suggested('77000000002'), isEmpty);
  });
  test(
    'una coincidencia normal no oculta sugerencias y se respeta la categoría',
    () {
      final extra = [
        ...products,
        {'id': 9, 'display_name': 'Aroz tostado'},
      ];
      final search = ProductSearchIndex(extra);
      expect(search.search('aroz').products.single['id'], 9);
      expect(search.search('aroz').suggestions.single.query, 'arroz');
      final scoped = search.search('aroz', accepts: (p) => p['id'] == 4);
      expect(scoped.products, isEmpty);
      expect(scoped.suggestions.single.query, 'arroz');
      expect(
        search.search('aroz', accepts: (p) => p['id'] == 9).suggestions,
        isEmpty,
      );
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
    expect(search.search('aroz').suggestions.single.query, 'arroz');
    final alternatives = ProductSearchIndex([
      for (final name in ['Capa', 'Cana', 'Casa', 'Cava', 'Caza'])
        {'id': name, 'display_name': name},
    ]);
    expect(alternatives.search('caaa').suggestions, hasLength(3));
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
    expect(search.search('quesoo 500g').suggestions.single.query, 'queso 500g');
    expect(
      search.search('quesoo 500 g').suggestions.single.query,
      'queso 500 g',
    );
    expect(search.search('quesoo 500 ml').suggestions, isEmpty);
    expect(search.search('queso 500 gramoo').suggestions, isEmpty);
  });
  test('corrige quajada y coller aunque el error esté en la primera letra', () {
    final search = ProductSearchIndex([
      {'id': 1, 'display_name': 'Cuajada fresca'},
      {'id': 2, 'display_name': 'Koller original'},
      {'id': 3, 'display_name': 'Producto Quajada especial'},
      {'id': 4, 'display_name': 'Producto Coller especial'},
    ]);
    expect(search.search('quajada').products.single['id'], 3);
    expect(search.search('quajada').suggestions.single.query, 'cuajada');
    expect(search.search('coller').products.single['id'], 4);
    expect(search.search('coller').suggestions.single.query, 'koller');
    expect(search.search('koller').products.single['id'], 2);
  });
  test(
    'una letra interior omitida en tres letras requiere corrección única',
    () {
      final products = <PosRecord>[
        {'id': 1, 'display_name': 'Anís 500 g'},
        {'id': 2, 'display_name': 'Anís 250 g'},
        {'id': 3, 'display_name': 'País'},
      ];
      final search = ProductSearchIndex(products);
      final result = search.search('ais');
      expect(result.products.single['id'], 3);
      expect(result.suggestions.single.query, 'anis');
      expect(result.suggestions.single.label, 'Anís');
      expect(search.search('ais 500 g').suggestions.single.query, 'anis 500 g');
      expect(search.search('ais 5000 g').suggestions, isEmpty);
      expect(search.search('nis').suggestions, isEmpty);
      expect(search.search('an').suggestions, isEmpty);
      final ambiguous = ProductSearchIndex([
        ...products,
        {'id': 4, 'display_name': 'Aids'},
      ]);
      expect(ambiguous.search('ais').suggestions, isEmpty);
    },
  );
  test('no corrige códigos alfanuméricos ni referencias exactas de letras', () {
    final search = ProductSearchIndex([
      {'id': 1, 'display_name': 'Producto', 'default_code': 'COLLER'},
      {'id': 2, 'display_name': 'Koller'},
      {'id': 3, 'display_name': 'ABCD 124'},
    ]);
    expect(search.search('COLLER').products.single['id'], 1);
    expect(search.search('COLLER').suggestions, isEmpty);
    expect(search.search('ABC124').suggestions, isEmpty);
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
