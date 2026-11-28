import 'package:flu_pos/domain/catalog_navigation.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final categories = <PosRecord>[
    {'id': 1, 'name': 'Carnes', 'sequence': 2, 'parent_id': false},
    {'id': 2, 'name': 'Lácteos', 'sequence': 1, 'parent_id': false},
    {
      'id': 3,
      'name': 'Quesos',
      'sequence': 0,
      'parent_id': [2, 'Lácteos'],
    },
  ];
  final products = <PosRecord>[
    {
      'id': 1,
      'name': 'Carne',
      'pos_categ_ids': [1],
      'pos_sequence': 1,
    },
    {
      'id': 2,
      'name': 'Leche',
      'pos_categ_ids': [2],
      'pos_sequence': 30,
    },
    {
      'id': 3,
      'name': 'Queso',
      'pos_categ_ids': [3],
      'pos_sequence': 2,
    },
    {'id': 4, 'name': 'Sin categoría', 'pos_categ_ids': [], 'pos_sequence': 0},
    {
      'id': 5,
      'name': 'Yogur',
      'pos_categ_ids': [2],
      'pos_sequence': 50,
      'is_favorite': true,
    },
  ];
  final navigation = CatalogNavigation(categories, []);
  Catalog catalog(bool grouped) =>
      Catalog({'products': products, 'group_products_by_category': grouped});
  List<List<int>> order(List<List<PosRecord>> groups) =>
      groups.map((group) => group.map((p) => p['id'] as int).toList()).toList();

  test('sin agrupar respeta favoritos y secuencia global del POS', () {
    expect(order(navigation.productGroups(catalog(false))), [
      [5, 4, 1, 3, 2],
    ]);
  });

  test(
    'agrupa por secuencia de categoría con subcategorías y sin categoría al final',
    () {
      expect(order(navigation.productGroups(catalog(true))), [
        [5, 2],
        [1],
        [3],
        [4],
      ]);
      expect(order(navigation.productGroups(catalog(true), category: 2)), [
        [5, 2],
        [3],
      ]);
      expect(order(navigation.productGroups(catalog(true), category: 3)), [
        [3],
      ]);
    },
  );

  test(
    'una actualización de la secuencia cambia el orden en la categoría correspondiente',
    () {
      final updated = Catalog({
        ...catalog(true).data,
        'products': [
          ...products,
          {
            'id': 6,
            'name': 'Crema',
            'pos_categ_ids': [2],
            'pos_sequence': 10,
          },
        ],
      });
      expect(order(navigation.productGroups(updated)), [
        [5, 6, 2],
        [1],
        [3],
        [4],
      ]);
    },
  );

  test(
    'conserva el orden recibido de Odoo cuando dos categorías tienen la misma secuencia',
    () {
      final sameSequence = CatalogNavigation([
        {'id': 9, 'name': 'Abarrotes', 'sequence': 1, 'parent_id': false},
        ...categories,
      ], []);
      final withExtraCategory = Catalog({
        ...catalog(true).data,
        'products': [
          ...products,
          {
            'id': 6,
            'name': 'Arroz',
            'pos_categ_ids': [9],
            'pos_sequence': 99,
          },
        ],
      });
      expect(order(sameSequence.productGroups(withExtraCategory)), [
        [6],
        [5, 2],
        [1],
        [3],
        [4],
      ]);
    },
  );

  test(
    'al buscar prioriza el nombre exacto y luego favoritos y coincidencias parciales',
    () {
      final searchCatalog = Catalog({
        'products': [
          {
            'id': 1,
            'name': 'Queso',
            'pos_categ_ids': [2],
            'pos_sequence': 100,
          },
          {
            'id': 2,
            'name': 'Pan con queso',
            'pos_categ_ids': [2],
            'pos_sequence': 1,
          },
          {
            'id': 3,
            'name': 'Arepa',
            'default_code': 'queso',
            'pos_categ_ids': [2],
            'pos_sequence': 0,
          },
          {
            'id': 4,
            'name': 'Queso favorito',
            'pos_categ_ids': [2],
            'pos_sequence': 999,
            'is_favorite': true,
          },
        ],
      });
      expect(order(navigation.productGroups(searchCatalog, search: 'queso')), [
        [1, 4, 2, 3],
      ]);
      expect(
        order(
          navigation.productGroups(searchCatalog, search: 'sin resultados'),
        ),
        isEmpty,
      );
    },
  );
}
