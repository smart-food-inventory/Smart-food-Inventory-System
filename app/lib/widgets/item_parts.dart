import 'package:flutter/material.dart';

import '../services/product_cache.dart';
import '../theme/freshtrack.dart';
import '../utils/expiry.dart';
import '../utils/inventory.dart';
import 'freshtrack_chrome.dart';
import 'source_image.dart';

/// Building blocks shared by the Fridge, Shopping and Calendar screens, so
/// an item looks the same wherever it appears.

typedef ItemImage = Future<String?> Function(InventoryItem item);

/// The product photo for a scanned item, from what the phone remembers
/// about its barcode (or Open Food Facts the first time).
Future<String?> productPhoto(InventoryItem item) async {
  if (item.barcode.isEmpty) return null;
  final product = await lookupProductCached(item.barcode);
  final url = product?.imageUrl ?? '';
  return url.isEmpty ? null : url;
}

/// Colours for an item's status: red expired, amber soon, green fresh,
/// grey when there is no date.
({Color fg, Color bg}) statusColors(int? days) {
  if (days == null) return (fg: Ft.muted, bg: Ft.borderSoft);
  if (days <= 0) return (fg: Ft.danger, bg: Ft.dangerSoft);
  if (days <= kExpiringSoonDays) return (fg: Ft.warn, bg: Ft.warnSoft);
  return (fg: Ft.greenDark, bg: Ft.greenSoft);
}

IconData typeIcon(String type) => switch (type) {
  'produce' => Icons.eco_outlined,
  'leftovers' => Icons.lunch_dining_outlined,
  _ => Icons.inventory_2_outlined,
};

String typeLabel(String type) => switch (type) {
  'produce' => 'Produce',
  'leftovers' => 'Leftovers',
  'barcode' => 'Packaged',
  _ => 'Item',
};

/// The item's picture: its product photo when one is known, otherwise an
/// icon for its type on the status colour.
class ItemThumb extends StatefulWidget {
  const ItemThumb({
    super.key,
    required this.item,
    required this.days,
    this.imageFor,
    this.size = 52,
  });

  final InventoryItem item;
  final int? days;
  final ItemImage? imageFor;
  final double size;

  @override
  State<ItemThumb> createState() => _ItemThumbState();
}

class _ItemThumbState extends State<ItemThumb> {
  String? _url;

  @override
  void initState() {
    super.initState();
    // A photo saved with the item (leftovers) wins over a barcode lookup.
    if (widget.item.image.isNotEmpty) {
      _url = widget.item.image;
      return;
    }
    widget.imageFor?.call(widget.item).then((url) {
      if (mounted && url != null) setState(() => _url = url);
    }, onError: (Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    final colors = statusColors(widget.days);
    final radius = BorderRadius.circular(widget.size * 0.27);
    final icon = Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(color: colors.bg, borderRadius: radius),
      child: Icon(
        typeIcon(widget.item.type),
        color: colors.fg,
        size: widget.size * 0.46,
      ),
    );
    final url = _url;
    if (url == null) return icon;
    return ClipRRect(
      borderRadius: radius,
      child: SourceImage(
        src: url,
        width: widget.size,
        height: widget.size,
        placeholder: icon,
      ),
    );
  }
}

/// Page title under the top bar, with one line saying what's on the page.
class FtPageTitle extends StatelessWidget {
  const FtPageTitle({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 28,
                    height: 1.1,
                    fontWeight: FontWeight.w800,
                    color: Ft.ink,
                    letterSpacing: -0.8,
                  ),
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 4),
                Text(
                  subtitle!,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: Ft.muted,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) trailing!,
      ],
    );
  }
}

/// Section heading inside a page, with an optional count or action.
class FtSectionTitle extends StatelessWidget {
  const FtSectionTitle({super.key, required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: Ft.ink,
                  letterSpacing: -0.3,
                ),
              ),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// What a page shows when it has nothing to list: what's missing and what
/// to do about it.
class FtEmptyState extends StatelessWidget {
  const FtEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(Ft.radius),
        boxShadow: Ft.cardShadow,
      ),
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: const BoxDecoration(
              color: Ft.greenSoft,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: Ft.greenDark, size: 26),
          ),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: Ft.ink,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13.5, color: Ft.muted),
          ),
        ],
      ),
    );
  }
}

/// A compact item row: photo, name, one line of detail and its status.
/// Used where items are listed but not edited (Calendar).
class ItemRow extends StatelessWidget {
  const ItemRow({
    super.key,
    required this.item,
    required this.detail,
    this.now,
    this.imageFor,
  });

  final InventoryItem item;
  final String detail;
  final DateTime? now;
  final ItemImage? imageFor;

  @override
  Widget build(BuildContext context) {
    final days = item.daysLeft(now: now);
    final colors = statusColors(days);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(Ft.radius),
        boxShadow: Ft.cardShadow,
      ),
      child: Row(
        children: [
          ItemThumb(
            key: ValueKey('thumb_${item.key}_${item.barcode}'),
            item: item,
            days: days,
            imageFor: imageFor,
            size: 44,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Ft.ink,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: Ft.muted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 130),
            child: FtPill(
              text: expiryPillText(days),
              background: colors.bg,
              foreground: colors.fg,
            ),
          ),
        ],
      ),
    );
  }
}
