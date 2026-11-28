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

class ProductSearchSuggestion {
  const ProductSearchSuggestion({required this.query, required this.label});
  final String query;
  final String label;
}

class ProductSearchResult {
  const ProductSearchResult(this.products, {this.suggestions = const []});
  final List<PosRecord> products;
  final List<ProductSearchSuggestion> suggestions;
}

class _Entry {
  _Entry(this.product) {
    final originals = [
      product['name'],
      product['display_name'],
    ].whereType<String>().toList();
    names = originals
        .map(normalizeProductSearch)
        .where((n) => n.isNotEmpty)
        .toSet()
        .toList();
    final tokens = names.expand(_tokens).toSet();
    words = tokens.where((t) => !_number.hasMatch(t)).toList();
    labels = {
      for (final token in originals.expand(_tokens))
        if (!_number.hasMatch(token)) normalizeProductSearch(token): token,
    };
    units = words.map((w) => _units[w]).whereType<String>().toSet();
    numbers = tokens.where(_number.hasMatch).map(_numeric).toSet();
  }
  final PosRecord product;
  late final List<String> names;
  late final List<String> words;
  late final Map<String, String> labels;
  late final Set<String> numbers;
  late final Set<String> units;
}

class _Correction {
  _Correction(this.word, this.target, this.label, this.quality);
  final int word;
  final String target;
  final String label;
  final int quality;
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
    final parts = _parts.allMatches(query).toList();
    final tokens = parts.map((part) => part[0]!).toList();
    final words = tokens.where((t) => !_number.hasMatch(t)).toList();
    final numbers = tokens.where(_number.hasMatch).map(_numeric).toSet();
    final units = numbers.isEmpty
        ? <String>{}
        : words.map((w) => _units[w]).whereType<String>().toSet();
    if (tokens.isEmpty) return const ProductSearchResult([]);
    final ranked = <(_Entry, int)>[];
    final corrections = <(int, String), _Correction>{};
    // References and compact alphanumeric codes never receive spelling advice.
    final canSuggest =
        exactCodes.isEmpty &&
        !(RegExp(r'\d').hasMatch(raw) &&
            RegExp(r'[a-z]').hasMatch(raw) &&
            !RegExp(r'\s').hasMatch(raw));
    for (final entry in _entries.where(allowed)) {
      if (exactCodes.contains(entry)) {
        ranked.add((entry, 7));
      }
      if (!entry.numbers.containsAll(numbers)) continue;
      if (!entry.units.containsAll(units)) continue;
      var quality = 0;
      final missing = <int>[];
      for (var position = 0; position < tokens.length; position++) {
        final word = tokens[position];
        if (_number.hasMatch(word)) continue;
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
          missing.add(position);
          if (missing.length > 1) break;
        } else {
          quality += match;
        }
      }
      if (missing.isNotEmpty) {
        if (canSuggest && missing.length == 1) {
          final position = missing.single;
          for (final target in entry.words) {
            if (_units.containsKey(target)) continue;
            if (_canCorrect(tokens[position], target)) {
              final key = (position, target);
              if (corrections[key] == null ||
                  quality < corrections[key]!.quality) {
                corrections[key] = _Correction(
                  position,
                  target,
                  entry.labels[target] ?? target,
                  quality,
                );
              }
            }
          }
        }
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

    ranked.sort(compare);
    final ids = <Object?>{};
    final products = ranked
        .map((e) => e.$1.product)
        .where((p) => ids.add(p['id']));
    // Short queries only get advice if the missing interior letter is unambiguous
    // within the eligible catalog. Multiple presentations count as one term.
    final shortAlternatives = <int, Set<String>>{};
    final candidates = corrections.values.toList();
    for (final correction in candidates) {
      if (tokens[correction.word].length == 3) {
        shortAlternatives
            .putIfAbsent(correction.word, () => {})
            .add(correction.target);
      }
    }
    candidates.sort((a, b) {
      final quality = a.quality.compareTo(b.quality);
      if (quality != 0) return quality;
      // Prefer an interior typo when otherwise equally close.
      final first = (tokens[a.word][0] == a.target[0] ? 0 : 1).compareTo(
        tokens[b.word][0] == b.target[0] ? 0 : 1,
      );
      return first != 0 ? first : a.target.compareTo(b.target);
    });
    final suggested = <String>{};
    final suggestions = <ProductSearchSuggestion>[];
    for (final correction in candidates) {
      if ((shortAlternatives[correction.word]?.length ?? 1) != 1) continue;
      final part = parts[correction.word];
      final corrected = query.replaceRange(
        part.start,
        part.end,
        correction.target,
      );
      if (!suggested.add(corrected)) continue;
      suggestions.add(
        ProductSearchSuggestion(
          query: corrected,
          label: query.replaceRange(part.start, part.end, correction.label),
        ),
      );
      if (suggestions.length == 3) break;
    }
    return ProductSearchResult(products.toList(), suggestions: suggestions);
  }
}

bool _canCorrect(String word, String target) {
  if (word == target) return false;
  if (word.length == 3) {
    return target.length == 4 &&
        word[0] == target[0] &&
        word[word.length - 1] == target[target.length - 1] &&
        _oneEdit(word, target);
  }
  return word.length >= 4 && _oneEdit(word, target);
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
