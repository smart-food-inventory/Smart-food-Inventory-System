import 'package:flutter/material.dart';

import '../theme/freshtrack.dart';
import '../utils/expiry.dart';
import '../utils/inventory.dart';

/// Produce in the fridge as a bar chart: a fresh / use soon / expired split,
/// then one bar per item showing the days it has left, soonest first.
///
/// Bars are capped at [maxDays] so a 6-week apple doesn't squash the rest.
class ProduceChartCard extends StatelessWidget {
  const ProduceChartCard({
    super.key,
    required this.items,
    this.now,
    this.maxRows = 8,
    this.onTapItem,
  });

  /// Any items; only `type == 'produce'` is charted.
  final List<InventoryItem> items;
  final DateTime? now;
  final int maxRows;
  final ValueChanged<InventoryItem>? onTapItem;

  static const maxDays = 14;

  @override
  Widget build(BuildContext context) {
    final produce = sortBySoonest(
      items.where((i) => i.type == 'produce').toList(),
      now: now,
    );
    if (produce.isEmpty) return const SizedBox.shrink();

    var fresh = 0, soon = 0, expired = 0, noDate = 0;
    for (final i in produce) {
      final d = i.daysLeft(now: now);
      if (d == null) {
        noDate++;
      } else if (d <= 0) {
        expired++;
      } else if (d <= kExpiringSoonDays) {
        soon++;
      } else {
        fresh++;
      }
    }
    final shown = produce.take(maxRows).toList();

    return Container(
      key: const Key('produce_chart'),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
      decoration: BoxDecoration(
        color: Ft.card,
        borderRadius: BorderRadius.circular(Ft.radiusSmall),
        border: Border.all(color: Ft.borderSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Produce: days left',
            style: TextStyle(
              color: Ft.ink,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          _SplitBar(fresh: fresh, soon: soon, expired: expired, noDate: noDate),
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              _Legend(color: Ft.green, text: 'Fresh $fresh'),
              _Legend(color: Ft.amber, text: 'Use soon $soon'),
              _Legend(color: Ft.danger, text: 'Expired $expired'),
              if (noDate > 0)
                _Legend(color: Ft.mutedLight, text: 'No date $noDate'),
            ],
          ),
          const SizedBox(height: 12),
          for (final item in shown)
            _ItemBar(
              item: item,
              days: item.daysLeft(now: now),
              onTap: onTapItem == null ? null : () => onTapItem!(item),
            ),
          if (produce.length > shown.length)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '+${produce.length - shown.length} more below',
                style: const TextStyle(color: Ft.muted, fontSize: 12.5),
              ),
            ),
          const SizedBox(height: 2),
          const Row(
            children: [
              SizedBox(width: 104),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [_Tick('0'), _Tick('1 wk'), _Tick('2 wk+')],
                ),
              ),
              SizedBox(width: 64),
            ],
          ),
        ],
      ),
    );
  }
}

Color _colorFor(int? days) {
  if (days == null) return Ft.mutedLight;
  if (days <= 0) return Ft.danger;
  if (days <= kExpiringSoonDays) return Ft.amber;
  return Ft.green;
}

String _labelFor(int? days) {
  if (days == null) return 'No date';
  if (days < 0) return 'Expired';
  if (days == 0) return 'Today';
  return days == 1 ? '1 day' : '$days days';
}

class _SplitBar extends StatelessWidget {
  const _SplitBar({
    required this.fresh,
    required this.soon,
    required this.expired,
    required this.noDate,
  });

  final int fresh, soon, expired, noDate;

  @override
  Widget build(BuildContext context) {
    final parts = [
      (fresh, Ft.green),
      (soon, Ft.amber),
      (expired, Ft.danger),
      (noDate, Ft.mutedLight),
    ].where((p) => p.$1 > 0).toList();
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        height: 12,
        child: Row(
          children: [
            for (final (count, color) in parts)
              Expanded(
                flex: count,
                child: ColoredBox(color: color),
              ),
          ],
        ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.text});

  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 5),
        Text(text, style: const TextStyle(color: Ft.inkSoft, fontSize: 12.5)),
      ],
    );
  }
}

class _ItemBar extends StatelessWidget {
  const _ItemBar({required this.item, required this.days, this.onTap});

  final InventoryItem item;
  final int? days;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = _colorFor(days);
    final d = days;
    final fraction = d == null
        ? 0.0
        : (d.clamp(0, ProduceChartCard.maxDays) / ProduceChartCard.maxDays)
              .toDouble();
    return InkWell(
      key: ValueKey('produce_bar_${item.key}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            SizedBox(
              width: 104,
              child: Text(
                item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Ft.ink,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, c) => Stack(
                  children: [
                    Container(
                      height: 12,
                      decoration: BoxDecoration(
                        color: Ft.borderSoft,
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                    if (d != null)
                      Container(
                        height: 12,
                        // Expired and today still get a stub so they show.
                        width: (c.maxWidth * fraction).clamp(12, c.maxWidth),
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            SizedBox(
              width: 64,
              child: Text(
                _labelFor(d),
                textAlign: TextAlign.right,
                style: TextStyle(
                  color: color == Ft.amber ? Ft.warn : color,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Tick extends StatelessWidget {
  const _Tick(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: const TextStyle(color: Ft.muted, fontSize: 11));
}
