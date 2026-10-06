import 'package:flutter/material.dart';

import '../theme/freshtrack.dart';

/// One tab in [FreshTrackNavBar].
class FtNavItem {
  const FtNavItem({required this.icon, required this.label});

  final IconData icon;
  final String label;
}

/// Bottom navigation from the hi-fi mockups: regular tabs with a raised,
/// round "Scan / Add" button sitting in the middle slot.
///
/// The centre button is an action, not a tab, so [currentIndex] and
/// [onTap] only ever refer to [items].
class FreshTrackNavBar extends StatelessWidget {
  const FreshTrackNavBar({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.onTap,
    required this.onScanAdd,
    this.centerSlot = 1,
  });

  final List<FtNavItem> items;
  final int currentIndex;
  final ValueChanged<int> onTap;
  final VoidCallback onScanAdd;

  /// How many tabs sit to the left of the Scan / Add button.
  final int centerSlot;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (var i = 0; i < items.length; i++) {
      if (i == centerSlot) children.add(_ScanAddButton(onTap: onScanAdd));
      children.add(
        _NavTab(
          key: Key('nav_${items[i].label.toLowerCase()}'),
          item: items[i],
          selected: i == currentIndex,
          onTap: () => onTap(i),
        ),
      );
    }
    if (centerSlot >= items.length) {
      children.add(_ScanAddButton(onTap: onScanAdd));
    }

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Ft.borderSoft)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 74,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: children,
          ),
        ),
      ),
    );
  }
}

class _NavTab extends StatelessWidget {
  const _NavTab({
    super.key,
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final FtNavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? Ft.green : Ft.muted;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 10, top: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(item.icon, size: 22, color: color),
              const SizedBox(height: 4),
              Text(
                item.label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScanAddButton extends StatelessWidget {
  const _ScanAddButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Semantics(
            button: true,
            label: 'Scan or add an item',
            child: GestureDetector(
              key: const Key('nav_scan_add'),
              onTap: onTap,
              child: Container(
                width: 48,
                height: 48,
                decoration: const BoxDecoration(
                  color: Ft.green,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: Color(0x4012A45C),
                      blurRadius: 12,
                      offset: Offset(0, 4),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.qr_code_scanner,
                  color: Colors.white,
                  size: 24,
                ),
              ),
            ),
          ),
          const SizedBox(height: 2),
          const Padding(
            padding: EdgeInsets.only(bottom: 6),
            child: Text(
              'Scan / Add',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: Ft.inkSoft,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
