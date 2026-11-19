import 'dart:convert';

/// USDA FoodKeeper fridge storage times (FSIS, public domain), bundled in
/// `assets/foodkeeper_fridge.json`.
///
/// Used to tell which items are perishable, so a fridge that ran warm
/// (see `climate.dart`) can point at the food that may no longer be safe,
/// and to show how long an item usually keeps in the fridge.
class FoodKeeperEntry {
  const FoodKeeperEntry({
    required this.name,
    this.subtitle = '',
    this.category = '',
    this.keywords = const [],
    required this.minDays,
    required this.maxDays,
    this.from = 'p',
  });

  final String name;
  final String subtitle;

  /// e.g. "Meat / Fresh", "Dairy Products & Eggs".
  final String category;
  final List<String> keywords;
  final int minDays;
  final int maxDays;

  /// What the days count from: "p" purchase, "d" cooking / preparing,
  /// "o" opening.
  final String from;

  /// Meat, poultry, seafood, dairy and eggs, deli and prepared food,
  /// vegetarian proteins, baby food, and anything cooked: what USDA says to
  /// throw out after more than 2 hours above 40 °F.
  bool get perishable =>
      from == 'd' ||
      const [
        'Meat /',
        'Poultry /',
        'Seafood /',
        'Dairy Products',
        'Deli & Prepared',
        'Vegetarian Proteins',
        'Baby Food',
      ].any(category.startsWith);

  /// "Keeps 3–5 days in the fridge" / "Keeps about 1 week…".
  String get keepsText {
    String span(int d) {
      if (d >= 60 && d % 30 == 0) return '${d ~/ 30} months';
      if (d >= 14 && d % 7 == 0) return '${d ~/ 7} weeks';
      return '$d days';
    }

    final when = switch (from) {
      'o' => ' after opening',
      'd' => ' after cooking',
      _ => '',
    };
    if (minDays == maxDays) {
      return 'Keeps about ${span(maxDays)} in the fridge$when';
    }
    if (maxDays <= 14) {
      return 'Keeps $minDays–$maxDays days in the fridge$when';
    }
    return 'Keeps ${span(minDays)} to ${span(maxDays)} in the fridge$when';
  }
}

/// Words that describe a different form of the food. An entry whose
/// subtitle uses them is only matched when the item's name has at least
/// one, so "Whole Milk" isn't read as canned evaporated milk.
const _formWords = {
  'canned',
  'evaporated',
  'condensed',
  'frozen',
  'dried',
  'dry',
  'homemade',
  'powdered',
  'jarred',
  'shelf',
  'smoked',
  'cooked',
  'raw',
  'lactose',
  'ultra',
};

/// Generic words that say nothing about which food it is.
const _filler = {
  'and',
  'or',
  'with',
  'in',
  'of',
  'the',
  'a',
  'such',
  'as',
  'etc',
  'parts',
  'part',
  'products',
  'product',
  'commercial',
  'fresh',
  'all',
};

/// Lower-case words, with a plural "s" / "es" / "ies" taken off.
List<String> foodWords(String text) {
  final out = <String>[];
  for (final raw in text.toLowerCase().split(RegExp('[^a-z]+'))) {
    if (raw.length < 2) continue;
    var w = raw;
    if (w.endsWith('ies') && w.length > 4) {
      w = '${w.substring(0, w.length - 3)}y';
    } else if (w.endsWith('oes') || w.endsWith('ches') || w.endsWith('shes')) {
      w = w.substring(0, w.length - 2);
    } else if (w.endsWith('s') && !w.endsWith('ss') && w.length > 3) {
      w = w.substring(0, w.length - 1);
    }
    out.add(w);
  }
  return out;
}

/// When nothing in FoodKeeper matches, these words still mark an item as
/// perishable, so a warm fridge doesn't skip it.
const _perishableWords = {
  'milk',
  'cream',
  'yogurt',
  'meat',
  'chicken',
  'turkey',
  'beef',
  'pork',
  'fish',
  'salmon',
  'shrimp',
  'egg',
  'cheese',
  'deli',
  'leftover',
  'tofu',
};

class FoodKeeper {
  const FoodKeeper(this.entries);

  /// Parses `assets/foodkeeper_fridge.json`.
  factory FoodKeeper.fromJson(String source) {
    final data = jsonDecode(source);
    final rows = data is Map ? data['rows'] : data;
    final entries = <FoodKeeperEntry>[];
    if (rows is List) {
      for (final r in rows) {
        if (r is! List || r.length < 7) continue;
        final min = r[4], max = r[5];
        if (min is! num || max is! num) continue;
        entries.add(
          FoodKeeperEntry(
            name: '${r[0]}',
            subtitle: '${r[1]}',
            category: '${r[2]}',
            keywords: '${r[3]}'
                .split(',')
                .map((k) => k.trim().toLowerCase())
                .where((k) => k.isNotEmpty)
                .toList(),
            minDays: min.toInt(),
            maxDays: max.toInt(),
            from: '${r[6]}',
          ),
        );
      }
    }
    return FoodKeeper(entries);
  }

  final List<FoodKeeperEntry> entries;

  /// The FoodKeeper entry an item name most likely means, or null.
  ///
  /// Every meaningful word of the entry's name must appear in the item's
  /// name ("Greek Yogurt" -> Yogurt). Ties go to the entry whose subtitle
  /// shares the most words ("Chicken Breast" -> chicken breast halves).
  FoodKeeperEntry? match(String itemName) {
    final item = foodWords(itemName).toSet();
    if (item.isEmpty) return null;
    FoodKeeperEntry? best;
    var bestScore = 0.0;
    for (final e in entries) {
      final nameWords = foodWords(e.name)
          .where((w) => !_filler.contains(w))
          .toSet();
      if (nameWords.isEmpty || !item.containsAll(nameWords)) continue;
      final sub = foodWords(e.subtitle).toSet();
      final forms = sub.where(_formWords.contains);
      if (forms.isNotEmpty && !forms.any(item.contains)) continue;
      final subHits = sub.where(item.contains).length;
      final score = nameWords.length * 10 + subHits - sub.length * 0.01;
      if (score > bestScore) {
        bestScore = score;
        best = e;
      }
    }
    return best;
  }

  /// True when [itemName] is food USDA says to throw out after 2 hours
  /// above 40 °F. Leftovers always count.
  bool isPerishable(String itemName, {String type = ''}) {
    if (type == 'leftovers') return true;
    final e = match(itemName);
    if (e != null) return e.perishable;
    return foodWords(itemName).any(_perishableWords.contains);
  }
}
