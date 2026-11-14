import 'pos.dart';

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
