import 'expiry.dart';

/// One row of `fridge_items`, read into a typed object so the Inventory
/// screen and its tests do not juggle raw maps.
///
/// Field names match the existing database contract; nothing new is stored.
class InventoryItem {
  const InventoryItem({
    required this.key,
    required this.name,
    required this.expiration,
    this.fullness = '🌕 Full',
    this.type = '',
    this.barcode = '',
    this.image = '',
  });

  factory InventoryItem.fromMap(String key, Map<dynamic, dynamic> map) {
    String text(String field) => (map[field] ?? '').toString();
    final fullness = text('fullness');
    return InventoryItem(
      key: key,
      name: text('name').isEmpty ? 'Unnamed item' : text('name'),
      expiration: text('expiration'),
      fullness: fullness.isEmpty ? '🌕 Full' : fullness,
      type: text('type'),
      barcode: text('barcode'),
      image: text('image'),
    );
  }

  /// Database key under `fridge_items`.
  final String key;
  final String name;

  /// ISO date, `YYYY-MM-DD`. Empty or unreadable means the date is unknown.
  final String expiration;
  final String fullness;

  /// "barcode", "produce" or "leftovers".
  final String type;
  final String barcode;

  /// A photo stored with the item: a data URI (leftovers) or a web address.
  /// Empty when there is none.
  final String image;

  int? daysLeft({DateTime? now}) => daysUntilExpiry(expiration, now: now);

  /// Expired, expiring within [kExpiringSoonDays], or missing a date.
  bool needsAttention({DateTime? now}) {
    final days = daysLeft(now: now);
    return days == null || days <= kExpiringSoonDays;
  }

  /// How full the container is, 0.0 to 1.0, for the progress bar.
  double get fullnessLevel {
    if (fullness.contains('3/4')) return 0.75;
    if (fullness.contains('1/2')) return 0.5;
    if (fullness.contains('1/4')) return 0.25;
    if (fullness.contains('Empty') || fullness.contains('Expired')) return 0.05;
    return 1.0;
  }

  /// Fullness without its moon emoji, e.g. "3/4".
  String get fullnessText {
    final parts = fullness.split(' ');
    return parts.length > 1 ? parts.sublist(1).join(' ') : fullness;
  }

  Map<String, dynamic> toMap() => {
    'name': name,
    'expiration': expiration,
    'fullness': fullness,
    'type': type,
    'barcode': barcode,
    if (image.isNotEmpty) 'image': image,
  };
}

/// Filter chips above the list.
enum InventoryFilter {
  all('All'),
  produce('Produce'),
  packaged('Packaged'),
  leftovers('Leftovers');

  const InventoryFilter(this.label);
  final String label;

  bool matches(InventoryItem item) {
    switch (this) {
      case InventoryFilter.all:
        return true;
      case InventoryFilter.produce:
        return item.type == 'produce';
      case InventoryFilter.packaged:
        return item.type == 'barcode';
      case InventoryFilter.leftovers:
        return item.type == 'leftovers';
    }
  }
}

/// Converts the snapshot value of `fridge_items` into items.
/// Tolerates null (empty fridge) and malformed rows.
List<InventoryItem> itemsFromSnapshot(Object? value) {
  if (value is! Map) return const [];
  final items = <InventoryItem>[];
  value.forEach((key, row) {
    if (row is Map) items.add(InventoryItem.fromMap(key.toString(), row));
  });
  return items;
}

/// Soonest expiry first, unknown dates last, then by name so the order is
/// stable between rebuilds.
List<InventoryItem> sortBySoonest(
  Iterable<InventoryItem> items, {
  DateTime? now,
}) {
  final list = items.toList();
  list.sort((a, b) {
    final byDate = expirySortKey(
      a.expiration,
      now: now,
    ).compareTo(expirySortKey(b.expiration, now: now));
    if (byDate != 0) return byDate;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  return list;
}

/// Case-insensitive name search plus a filter chip.
List<InventoryItem> applySearchAndFilter(
  Iterable<InventoryItem> items, {
  String query = '',
  InventoryFilter filter = InventoryFilter.all,
}) {
  final q = query.trim().toLowerCase();
  return items
      .where((item) => filter.matches(item))
      .where((item) => q.isEmpty || item.name.toLowerCase().contains(q))
      .toList();
}

/// Numbers for the three stat cards.
class InventorySummary {
  const InventorySummary({
    required this.total,
    required this.expiringSoon,
    required this.freshPercent,
  });

  factory InventorySummary.of(Iterable<InventoryItem> items, {DateTime? now}) {
    final list = items.toList();
    final attention = list.where((i) => i.needsAttention(now: now)).length;
    final fresh = list.length - attention;
    return InventorySummary(
      total: list.length,
      expiringSoon: attention,
      freshPercent: list.isEmpty ? 100 : (fresh * 100 / list.length).round(),
    );
  }

  final int total;

  /// Expired, expiring soon, or missing a date.
  final int expiringSoon;

  /// Share of items that are comfortably in date. An empty fridge counts
  /// as 100%: nothing in it is going off.
  final int freshPercent;
}

/// Short text for the coloured pill on each card.
String expiryPillText(int? days) {
  if (days == null) return 'No date';
  if (days < 0) return 'Expired';
  if (days == 0) return 'Today!';
  if (days == 1) return 'Tomorrow';
  return '$days days';
}
