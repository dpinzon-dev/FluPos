import 'pos.dart';
import 'product_search.dart';

class CatalogNavigation {
  CatalogNavigation(List<PosRecord> categories, List<int> allowed)
    : _byId = {for (final row in categories) row['id'] as int: row},
      _allowed = allowed.toSet();

  final Map<int, PosRecord> _byId;
  final Set<int> _allowed;

  List<int> path(int? id) {
    final path = <int>[];
    while (id != null && _byId.containsKey(id) && !path.contains(id)) {
      path.insert(0, id);
      id = relation(_byId[id]!['parent_id']);
    }
    return path;
  }

  Iterable<PosRecord> get visible => _allowed.isEmpty
      ? _byId.values
      : _byId.values.where((row) {
          final id = row['id'] as int;
          return path(id).any(_allowed.contains) ||
              _allowed.any((allowed) => path(allowed).contains(id));
        });

  Iterable<PosRecord> children(int? parent) => visible.where(
    (row) =>
        relation(row['parent_id']) == parent ||
        (parent == null && !_byId.containsKey(relation(row['parent_id']))),
  );

  bool includes(PosRecord product, int? category) =>
      category == null ||
      ids(
        product['pos_categ_ids'],
      ).any((id) => id == category || path(id).contains(category));

  List<List<PosRecord>> productGroups(
    Catalog catalog, {
    int? category,
    String search = '',
    ProductSearchResult? result,
  }) {
    final query = search.trim().toLowerCase();
    final matching = query.isEmpty
        ? (catalog.products.where((p) => includes(p, category)).toList()
            ..sort(comparePosProducts))
        : (result ??
                  searchProducts(catalog, category: category, search: search))
              .products;
    if (query.isNotEmpty) return matching.isEmpty ? [] : [matching];
    if (catalog.data['group_products_by_category'] != true) {
      return matching.isEmpty ? [] : [matching];
    }
    final visibleCategories = visible.toList();
    final categoryOrder = {
      for (var index = 0; index < visibleCategories.length; index++)
        visibleCategories[index]['id']: index,
    };
    final categories =
        visibleCategories
            .where(
              (row) =>
                  category == null || path(row['id'] as int).contains(category),
            )
            .toList()
          ..sort((a, b) {
            final parent = (relation(a['parent_id']) == null ? 0 : 1).compareTo(
              relation(b['parent_id']) == null ? 0 : 1,
            );
            if (parent != 0) return parent;
            final sequence = number(
              a['sequence'],
            ).compareTo(number(b['sequence']));
            return sequence != 0
                ? sequence
                : categoryOrder[a['id']]!.compareTo(categoryOrder[b['id']]!);
          });
    final grouped = <int, List<PosRecord>>{};
    for (final product in matching) {
      final productCategories = ids(product['pos_categ_ids'] ?? []);
      for (final id in productCategories.isEmpty ? [0] : productCategories) {
        grouped.putIfAbsent(id, () => []).add(product);
      }
    }
    return [
      for (final group in categories) ?grouped[group['id']],
      if (category == null) ?grouped[0],
    ];
  }

  ProductSearchResult searchProducts(
    Catalog catalog, {
    int? category,
    String search = '',
  }) => ProductSearchIndex.forCatalog(
    catalog,
  ).search(search, accepts: (p) => includes(p, category));
}

int comparePosSearchResults(PosRecord a, PosRecord b, String query) {
  final favorite = (b['is_favorite'] == true ? 1 : 0).compareTo(
    a['is_favorite'] == true ? 1 : 0,
  );
  if (favorite != 0) return favorite;
  final firstName = (a['name'] ?? a['display_name']).toString().toLowerCase();
  final secondName = (b['name'] ?? b['display_name']).toString().toLowerCase();
  final first = firstName.indexOf(query);
  final second = secondName.indexOf(query);
  final nameMatch = (first == -1 ? 1 : 0).compareTo(second == -1 ? 1 : 0);
  if (nameMatch != 0) return nameMatch;
  final position = first.compareTo(second);
  if (position != 0) return position;
  final name = firstName.compareTo(secondName);
  return name != 0 ? name : number(a['id']).compareTo(number(b['id']));
}

int comparePosProducts(PosRecord a, PosRecord b) {
  final favorite = (b['is_favorite'] == true ? 1 : 0).compareTo(
    a['is_favorite'] == true ? 1 : 0,
  );
  if (favorite != 0) return favorite;
  final sequence = number(
    a['pos_sequence'],
  ).compareTo(number(b['pos_sequence']));
  if (sequence != 0) return sequence;
  final name = (a['name'] ?? a['display_name'])
      .toString()
      .toLowerCase()
      .compareTo((b['name'] ?? b['display_name']).toString().toLowerCase());
  return name != 0 ? name : number(a['id']).compareTo(number(b['id']));
}
