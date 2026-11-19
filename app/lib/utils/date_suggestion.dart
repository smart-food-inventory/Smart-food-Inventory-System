import 'food_keeper.dart';

/// A suggested "use by" date for an item that was saved without one.
class DateSuggestion {
  const DateSuggestion({
    required this.date,
    required this.label,
    required this.entry,
  });

  /// Day the item should be used by. Date only, no time of day.
  final DateTime date;

  /// Short text for the card, e.g. "USDA: 7–14 days in the fridge".
  final String label;

  /// The FoodKeeper row the suggestion came from.
  final FoodKeeperEntry entry;
}

/// Suggests a date for [name] from the USDA fridge times in [keeper].
///
/// The date is [addedAt] plus the shortest fridge time in the table, so the
/// suggestion errs on the early side. [name] is matched with
/// [FoodKeeper.match], which ignores case and matches whole words, and
/// prefers the entry with the most matching words (so "Cream cheese" gets
/// the cream cheese row, not the cheese row).
///
/// Returns null when nothing in the table matches.
DateSuggestion? suggestExpiry({
  required String name,
  required DateTime addedAt,
  required FoodKeeper keeper,
}) {
  final entry = keeper.match(name);
  if (entry == null) return null;

  final start = DateTime(addedAt.year, addedAt.month, addedAt.day);
  final date = DateTime(start.year, start.month, start.day + entry.minDays);

  final when = switch (entry.from) {
    'o' => ' after opening',
    'd' => ' after cooking',
    _ => '',
  };
  final range = fridgeDaysText(entry.minDays, entry.maxDays);
  return DateSuggestion(
    date: date,
    label: 'USDA: $range in the fridge$when',
    entry: entry,
  );
}

/// "5–7 days", "3 days", "1 day". Equal bounds give one number.
String fridgeDaysText(int minDays, int maxDays) {
  if (minDays == maxDays) {
    return minDays == 1 ? '1 day' : '$minDays days';
  }
  return '$minDays–$maxDays days';
}
