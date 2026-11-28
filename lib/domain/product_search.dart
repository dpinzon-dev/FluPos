import 'pos.dart';

String normalizeProductSearch(String value) {
  const accents = {
    'á': 'a',
    'à': 'a',
    'ä': 'a',
    'â': 'a',
    'ã': 'a',
    'é': 'e',
    'è': 'e',
    'ë': 'e',
    'ê': 'e',
    'í': 'i',
    'ì': 'i',
    'ï': 'i',
    'î': 'i',
    'ó': 'o',
    'ò': 'o',
    'ö': 'o',
    'ô': 'o',
    'õ': 'o',
    'ú': 'u',
    'ù': 'u',
    'ü': 'u',
    'û': 'u',
    'ç': 'c',
  };
  return value
      .toLowerCase()
      .replaceAll('n\u0303', 'ñ')
      .split('')
      .map((c) => accents[c] ?? c)
      .join()
      .replaceAll(RegExp(r'[\u0300-\u036f]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

final _parts = RegExp(
  r'\d+(?:[.,]\d+)?|[^\s\d.,:;/\\()\[\]{}_\-+*%&]+',
  unicode: true,
);
final _number = RegExp(r'^\d');
const _units = {
  'g': 'g',
  'gr': 'g',
  'gramo': 'g',
  'gramos': 'g',
  'kg': 'kg',
  'kilo': 'kg',
  'kilos': 'kg',
  'kilogramo': 'kg',
  'kilogramos': 'kg',
  'ml': 'ml',
  'mililitro': 'ml',
  'mililitros': 'ml',
  'l': 'l',
  'lt': 'l',
  'litro': 'l',
  'litros': 'l',
};
List<String> _tokens(String text) =>
    _parts.allMatches(text).map((m) => m[0]!).toList();
String _numeric(String token) {
  final parts = token.replaceAll(',', '.').split('.');
  final integer = parts.first.replaceFirst(RegExp(r'^0+(?=\d)'), '');
  final fraction = parts.length == 1
      ? ''
      : parts.last.replaceFirst(RegExp(r'0+$'), '');
  return fraction.isEmpty ? integer : '$integer.$fraction';
}

class ProductSearchResult {
  const ProductSearchResult(this.products, {this.approximate = false});
  final List<PosRecord> products;
  final bool approximate;
}

class _Entry {
  _Entry(this.product) {
    names = [product['name'], product['display_name']]
        .whereType<String>()
        .map(normalizeProductSearch)
        .where((n) => n.isNotEmpty)
        .toSet()
        .toList();
    final tokens = names.expand(_tokens).toSet();
    words = tokens.where((t) => !_number.hasMatch(t)).toList();
    units = words.map((w) => _units[w]).whereType<String>().toSet();
    numbers = tokens.where(_number.hasMatch).map(_numeric).toSet();
  }
  final PosRecord product;
  late final List<String> names;
  late final List<String> words;
  late final Set<String> numbers;
  late final Set<String> units;
}

class ProductSearchIndex {
  ProductSearchIndex(List<PosRecord> products)
    : _entries = products.map(_Entry.new).toList() {
    for (final entry in _entries) {
      for (final field in ['barcode', 'default_code']) {
        final code = entry.product[field];
        if (code is String && code.trim().isNotEmpty) {
          _codes.putIfAbsent(code.trim().toLowerCase(), () => []).add(entry);
          if (field == 'default_code') {
            final prefix = RegExp(
              r'^([a-z]{2,})[-_/#]',
            ).firstMatch(code.toLowerCase())?[1];
            if (prefix != null) _prefixes.add(prefix);
          }
        }
      }
    }
  }
  static final _indexes = Expando<ProductSearchIndex>();
  static ProductSearchIndex forCatalog(Catalog catalog) {
    final key = catalog.data['products'] as List;
    return _indexes[key] ??= ProductSearchIndex(catalog.products);
  }

  final List<_Entry> _entries;
  final _codes = <String, List<_Entry>>{};
  final _prefixes = <String>{};

  ProductSearchResult search(
    String input, {
    bool Function(PosRecord)? accepts,
  }) {
    final raw = input.trim().toLowerCase();
    final query = normalizeProductSearch(input);
    bool allowed(_Entry e) => accepts?.call(e.product) ?? true;
    final exactCodes = (_codes[raw] ?? []).where(allowed).toSet();
    final prefix = RegExp(r'^([a-z]{2,})[-_/#]').firstMatch(raw)?[1];
    final codeOnly =
        RegExp(r'^\d{6,}$').hasMatch(raw) ||
        (prefix != null && _prefixes.contains(prefix));
    if (codeOnly) {
      return ProductSearchResult(exactCodes.map((e) => e.product).toList());
    }
    final tokens = _tokens(query);
    final words = tokens.where((t) => !_number.hasMatch(t)).toList();
    final numbers = tokens.where(_number.hasMatch).map(_numeric).toSet();
    final units = numbers.isEmpty
        ? <String>{}
        : words.map((w) => _units[w]).whereType<String>().toSet();
    if (tokens.isEmpty) return const ProductSearchResult([]);
    final ranked = <(_Entry, int)>[];
    final approximate = <(_Entry, int)>[];
    for (final entry in _entries.where(allowed)) {
      if (exactCodes.contains(entry)) {
        ranked.add((entry, 7));
      }
      if (!entry.numbers.containsAll(numbers)) continue;
      if (!entry.units.containsAll(units)) continue;
      var quality = 0;
      var errors = 0;
      var rejected = false;
      for (final word in words) {
        if (numbers.isNotEmpty && _units.containsKey(word)) continue;
        var match = 3;
        for (final target in entry.words) {
          if (target == word) {
            match = 0;
            break;
          }
          if (target.startsWith(word) && match > 1) match = 1;
          if (word.length >= 3 && target.contains(word) && match > 2) match = 2;
        }
        if (match == 3) {
          if (word.length >= 4 &&
              entry.words.any((target) => _oneEdit(word, target))) {
            errors++;
          } else {
            rejected = true;
            break;
          }
        } else {
          quality += match;
        }
      }
      if (rejected || errors > 1) continue;
      if (errors == 1) {
        approximate.add((entry, quality));
        continue;
      }
      final rank = entry.names.contains(query)
          ? 0
          : entry.names.any((name) => name.startsWith(query))
          ? 1
          : entry.names.any((name) => name.contains(query))
          ? 2
          : quality == 0
          ? 3
          : quality <= words.length
          ? 4
          : 5;
      ranked.add((entry, rank));
    }
    int compare((_Entry, int) a, (_Entry, int) b) {
      final rank = a.$2.compareTo(b.$2);
      if (rank != 0) return rank;
      final favorite = (b.$1.product['is_favorite'] == true ? 1 : 0).compareTo(
        a.$1.product['is_favorite'] == true ? 1 : 0,
      );
      if (favorite != 0) return favorite;
      final first = a.$1.names.firstOrNull ?? '';
      final second = b.$1.names.firstOrNull ?? '';
      final name = first.compareTo(second);
      return name != 0
          ? name
          : number(a.$1.product['id']).compareTo(number(b.$1.product['id']));
    }

    final fuzzy = ranked.isEmpty;
    final found = fuzzy ? approximate : ranked;
    found.sort(compare);
    final ids = <Object?>{};
    final products = found
        .map((e) => e.$1.product)
        .where((p) => ids.add(p['id']));
    return ProductSearchResult(
      (fuzzy ? products.take(6) : products).toList(),
      approximate: fuzzy && found.isNotEmpty,
    );
  }
}

bool _oneEdit(String a, String b) {
  if ((a.length - b.length).abs() > 1 || b.length < 3) return false;
  var i = 0, j = 0, edits = 0;
  while (i < a.length && j < b.length) {
    if (a[i] == b[j]) {
      i++;
      j++;
      continue;
    }
    if (++edits > 1) return false;
    if (a.length == b.length &&
        i + 1 < a.length &&
        j + 1 < b.length &&
        a[i] == b[j + 1] &&
        a[i + 1] == b[j]) {
      i += 2;
      j += 2;
    } else if (a.length > b.length) {
      i++;
    } else if (b.length > a.length) {
      j++;
    } else {
      i++;
      j++;
    }
  }
  return edits + (a.length - i) + (b.length - j) <= 1;
}
