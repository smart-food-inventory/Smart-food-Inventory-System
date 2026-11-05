import 'inventory.dart';

/// What happened to an item when it left the fridge (FR-12).
enum ItemOutcome {
  eaten('eaten'),
  tossed('tossed');

  const ItemOutcome(this.value);
  final String value;
}

/// How far back the waste summary looks.
const kWasteWindowDays = 30;

/// The record kept in `history/` when an item is eaten or thrown out, so
/// the waste summary can count it after it's gone from the fridge.
Map<String, Object?> historyEntry(
  InventoryItem item,
  ItemOutcome outcome, {
  required Object at,
}) => {
  'name': item.name,
  'outcome': outcome.value,
  'expiration': item.expiration,
  'type': item.type,
  'at': at,
};

/// Eaten vs. thrown out over the last [kWasteWindowDays] days (FR-14).
class WasteSummary {
  const WasteSummary({required this.eaten, required this.tossed});

  /// Counts the entries in a `history` snapshot value made within the
  /// window ending at [now]. Unreadable entries are skipped.
  factory WasteSummary.fromHistory(Object? value, {DateTime? now}) {
    final end = now ?? DateTime.now();
    final start = end.subtract(const Duration(days: kWasteWindowDays));
    var eaten = 0;
    var tossed = 0;
    final entries = value is Map
        ? value.values
        : value is List
        ? value
        : const [];
    for (final e in entries) {
      if (e is! Map) continue;
      final at = e['at'];
      if (at is! num) continue;
      final when = DateTime.fromMillisecondsSinceEpoch(at.toInt());
      if (when.isBefore(start) ||
          when.isAfter(end.add(const Duration(days: 1)))) {
        continue;
      }
      if (e['outcome'] == ItemOutcome.eaten.value) eaten++;
      if (e['outcome'] == ItemOutcome.tossed.value) tossed++;
    }
    return WasteSummary(eaten: eaten, tossed: tossed);
  }

  final int eaten;
  final int tossed;

  int get total => eaten + tossed;
  bool get isEmpty => total == 0;

  /// Share of finished items that were eaten rather than thrown out.
  int get usedPercent => total == 0 ? 100 : (eaten * 100 / total).round();

  /// "12 eaten, 3 thrown out"
  String get text {
    final thrown = tossed == 1 ? '1 thrown out' : '$tossed thrown out';
    return '$eaten eaten, $thrown';
  }
}
