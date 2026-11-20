import 'package:flutter/material.dart';

import '../theme/freshtrack.dart';
import '../utils/date_suggestion.dart';
import '../utils/food_keeper.dart';
import '../utils/inventory.dart';

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// "Nov 24".
String shortDate(DateTime d) => '${_months[d.month - 1]} ${d.day}';

/// What the USDA FoodKeeper says about an item, under its status row in the
/// Fridge list: a muted "Keeps 3–5 days in the fridge (USDA)" line, and for
/// an item with no date a one-tap "Use Nov 24 (USDA)" chip.
///
/// Shows nothing when the name isn't in the table.
class UsdaHint extends StatelessWidget {
  const UsdaHint({
    super.key,
    required this.item,
    required this.keeper,
    required this.onUseDate,
    this.now,
  });

  final InventoryItem item;
  final FoodKeeper keeper;

  /// Called with the suggested date when the chip is tapped.
  final ValueChanged<DateTime> onUseDate;

  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final suggestion = suggestExpiry(
      name: item.name,
      addedAt: now ?? DateTime.now(),
      keeper: keeper,
    );
    if (suggestion == null) return const SizedBox.shrink();

    final needsDate = item.daysLeft(now: now) == null;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${suggestion.entry.keepsText} (USDA)',
            key: ValueKey('usda_keeps_${item.key}'),
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: Ft.muted,
            ),
          ),
          if (needsDate)
            Semantics(
              container: true,
              button: true,
              onTap: () => onUseDate(suggestion.date),
              label:
                  'Use ${shortDate(suggestion.date)} as the expiration '
                  'date, from USDA fridge times.',
              excludeSemantics: true,
              child: InkWell(
                key: ValueKey('usda_use_${item.key}'),
                onTap: () => onUseDate(suggestion.date),
                borderRadius: BorderRadius.circular(999),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    widthFactor: 1,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Ft.greenSoft,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        'Use ${shortDate(suggestion.date)} (USDA)',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: Ft.greenDark,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
