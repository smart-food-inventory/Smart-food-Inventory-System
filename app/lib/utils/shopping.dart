import 'expiry.dart';
import 'inventory.dart';

/// One line of the shopping list (`shopping_cart/<key>`).
class CartEntry {
  const CartEntry({required this.key, required this.name, this.bought = false});

  final String key;
  final String name;

  /// Ticked off in the shop. Stored as `bought: true`; absent means false.
  final bool bought;
}

/// Reads `shopping_cart`, tolerating null and malformed rows.
List<CartEntry> cartFromSnapshot(Object? value) {
  if (value is! Map) return const [];
  final out = <CartEntry>[];
  value.forEach((key, row) {
    if (row is! Map) return;
    final name = (row['name'] ?? '').toString().trim();
    if (name.isEmpty) return;
    out.add(
      CartEntry(key: key.toString(), name: name, bought: row['bought'] == true),
    );
  });
  return out;
}

/// Why something in the fridge is worth buying again.
enum RebuyReason {
  expired('Expired'),
  expiringSoon('Expires soon'),
  runningLow('Running low');

  const RebuyReason(this.label);
  final String label;
}

class Rebuy {
  const Rebuy(this.item, this.reason);
  final InventoryItem item;
  final RebuyReason reason;
}

/// Fridge items worth buying again: expired, expiring within
/// [kExpiringSoonDays], or half full or less. One per name, most urgent
/// first, leaving out anything already on the list.
List<Rebuy> rebuySuggestions(
  Iterable<InventoryItem> items,
  Iterable<CartEntry> cart, {
  DateTime? now,
}) {
  final onList = {for (final c in cart) c.name.toLowerCase()};
  final seen = <String>{};
  final out = <Rebuy>[];
  for (final item in sortBySoonest(items, now: now)) {
    final name = item.name.toLowerCase();
    if (onList.contains(name) || seen.contains(name)) continue;
    final days = item.daysLeft(now: now);
    final RebuyReason? reason;
    if (days != null && days < 0) {
      reason = RebuyReason.expired;
    } else if (days != null && days <= kExpiringSoonDays) {
      reason = RebuyReason.expiringSoon;
    } else if (item.fullnessLevel <= 0.5) {
      reason = RebuyReason.runningLow;
    } else {
      reason = null;
    }
    if (reason == null) continue;
    seen.add(name);
    out.add(Rebuy(item, reason));
  }
  return out;
}
