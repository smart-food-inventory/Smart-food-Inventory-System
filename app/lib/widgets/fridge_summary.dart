import 'package:flutter/material.dart';

import '../theme/freshtrack.dart';
import '../utils/expiry.dart';
import '../utils/inventory.dart';

/// The summary at the top of the Fridge screen: one sentence saying what
/// needs doing, a bar showing how the fridge splits into expired / use soon
/// / no date / fresh, and the three headline numbers.
class FridgeSummaryPanel extends StatelessWidget {
  const FridgeSummaryPanel({
    super.key,
    required this.items,
    required this.summary,
    this.now,
  });

  final List<InventoryItem> items;
  final InventorySummary summary;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    var expired = 0, soon = 0, undated = 0, fresh = 0;
    for (final item in items) {
      final days = item.daysLeft(now: now);
      if (days == null) {
        undated++;
      } else if (days < 0) {
        expired++;
      } else if (days <= kExpiringSoonDays) {
        soon++;
      } else {
        fresh++;
      }
    }

    final String headline;
    if (items.isEmpty) {
      headline = 'Nothing in here yet';
    } else if (expired > 0 && soon > 0) {
      headline = '$expired expired, $soon to use soon';
    } else if (expired > 0) {
      headline = '$expired expired';
    } else if (soon > 0) {
      headline = '$soon to use soon';
    } else if (undated > 0) {
      headline = '$undated ${undated == 1 ? 'needs' : 'need'} a date';
    } else {
      headline = 'Everything is fresh';
    }
    final detail = items.isEmpty
        ? 'Scan a barcode or add produce to start tracking.'
        : '$fresh of ${items.length} '
              '${items.length == 1 ? 'item is' : 'items are'} '
              'comfortably in date';

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Ft.forest,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            headline,
            key: const Key('fridge_headline'),
            style: const TextStyle(
              fontSize: 24,
              height: 1.15,
              fontWeight: FontWeight.w800,
              color: Colors.white,
              letterSpacing: -0.6,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            detail,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              color: Color(0xCCFFFFFF),
            ),
          ),
          if (items.isNotEmpty) ...[
            const SizedBox(height: 14),
            _SplitBar(
              parts: [
                (count: expired, color: Ft.coral, label: 'expired'),
                (count: soon, color: Ft.honey, label: 'use soon'),
                (
                  count: undated,
                  color: const Color(0x66FFFFFF),
                  label: 'no date',
                ),
                (count: fresh, color: Ft.mint, label: 'fresh'),
              ],
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _Figure(
                  key: const Key('stat_total'),
                  value: '${summary.total}',
                  label: 'Total items',
                ),
              ),
              Expanded(
                child: _Figure(
                  key: const Key('stat_expiring'),
                  value: '${summary.expiringSoon}',
                  label: 'Need attention',
                ),
              ),
              Expanded(
                child: _Figure(
                  key: const Key('stat_fresh'),
                  value: '${summary.freshPercent}%',
                  label: 'Fresh score',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A single bar split in proportion to each count, with a legend under it
/// for the parts that are not zero.
class _SplitBar extends StatelessWidget {
  const _SplitBar({required this.parts});

  final List<({int count, Color color, String label})> parts;

  @override
  Widget build(BuildContext context) {
    final shown = parts.where((p) => p.count > 0).toList();
    return Semantics(
      container: true,
      label: shown.map((p) => '${p.count} ${p.label}').join(', '),
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: SizedBox(
              height: 10,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < shown.length; i++) ...[
                    if (i > 0) const SizedBox(width: 2),
                    Expanded(
                      flex: shown[i].count,
                      child: ColoredBox(color: shown[i].color),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              for (final p in shown)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: p.color,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${p.count} ${p.label}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xE6FFFFFF),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure({super.key, required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: '$label: $value',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: Colors.white,
              letterSpacing: -0.4,
            ),
          ),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: Color(0xB3FFFFFF),
            ),
          ),
        ],
      ),
    );
  }
}
