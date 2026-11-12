import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';

import '../services/offline_sync.dart';
import '../services/product_cache.dart';
import '../services/user_db.dart';
import '../theme/freshtrack.dart';
import '../utils/expiry.dart';
import '../utils/inventory.dart';
import '../utils/item_validation.dart';
import '../utils/waste.dart';
import '../widgets/freshtrack_chrome.dart';
import '../widgets/fullness_picker.dart';
import 'add_item_screen.dart';

/// Inventory-Screen, built to the "Fridge Inventory" hi-fi mockup.
///
/// This widget only connects Firebase to [FridgeView]; everything visible
/// lives in [FridgeView] so it can be widget-tested without a database.
class FridgeScreen extends StatelessWidget {
  const FridgeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ref = userRef('fridge_items');
    keepOffline(ref);
    final history = userRef('history');
    keepOffline(history);

    // Eaten or thrown out: keep a note for the waste summary (FR-12, FR-14),
    // then take it off the list.
    void finish(InventoryItem item, ItemOutcome outcome) {
      history.push().set(
        historyEntry(item, outcome, at: ServerValue.timestamp),
      );
      ref.child(item.key).remove();
    }

    return Scaffold(
      body: SafeArea(
        child: StreamBuilder(
          stream: ref.onValue,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const Center(
                child: Text(
                  'Could not load your fridge. Check your connection.',
                ),
              );
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            return StreamBuilder(
              stream: history.limitToLast(500).onValue,
              builder: (context, historySnap) => FridgeView(
                items: itemsFromSnapshot(snapshot.data!.snapshot.value),
                waste: historySnap.hasData
                    ? WasteSummary.fromHistory(historySnap.data!.snapshot.value)
                    : null,
                imageFor: _productPhoto,
                onEaten: (item) => finish(item, ItemOutcome.eaten),
                onTossed: (item) => finish(item, ItemOutcome.tossed),
                onDelete: (item) => ref.child(item.key).remove(),
                onUpdate: (item, changes) =>
                    ref.child(item.key).update(changes),
                onAddItem: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const AddItemScreen()),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// The product photo for a scanned item, from what the phone remembers
/// about its barcode (or Open Food Facts the first time).
Future<String?> _productPhoto(InventoryItem item) async {
  if (item.barcode.isEmpty) return null;
  final product = await lookupProductCached(item.barcode);
  final url = product?.imageUrl ?? '';
  return url.isEmpty ? null : url;
}

typedef ItemAction = void Function(InventoryItem item);
typedef ItemImage = Future<String?> Function(InventoryItem item);
typedef ItemUpdate = void Function(
  InventoryItem item,
  Map<String, Object?> changes,
);

/// Everything on the Inventory-Screen below the status bar.
class FridgeView extends StatefulWidget {
  const FridgeView({
    super.key,
    required this.items,
    required this.onEaten,
    required this.onDelete,
    required this.onUpdate,
    required this.onAddItem,
    this.onTossed,
    this.waste,
    this.now,
    this.imageFor,
  });

  final List<InventoryItem> items;
  final ItemAction onEaten;
  final ItemAction onDelete;

  /// "Threw it out" in the item menu; hidden when null.
  final ItemAction? onTossed;

  /// Eaten vs. thrown out lately; the card is hidden while null or empty.
  final WasteSummary? waste;
  final ItemUpdate onUpdate;
  final VoidCallback onAddItem;

  /// Fixed "today" for tests. Defaults to the real date.
  final DateTime? now;

  /// Finds a product photo for an item (packaged items with a barcode);
  /// items show their type icon while null or when there is no photo.
  final ItemImage? imageFor;

  @override
  State<FridgeView> createState() => _FridgeViewState();
}

class _FridgeViewState extends State<FridgeView> {
  final _search = TextEditingController();
  InventoryFilter _filter = InventoryFilter.all;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.now;
    final summary = InventorySummary.of(widget.items, now: now);
    final visible = sortBySoonest(
      applySearchAndFilter(widget.items, query: _search.text, filter: _filter),
      now: now,
    );
    final attention = visible.where((i) => i.needsAttention(now: now)).toList();
    final fresh = visible.where((i) => !i.needsAttention(now: now)).toList();

    return ListView(
      key: const Key('fridge_list'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        // Link fridge and Sign out live in the account menu (the avatar).
        FreshTrackTopBar(hasAlerts: summary.expiringSoon > 0),
        const SizedBox(height: 16),
        _StatsRow(summary: summary),
        if (widget.waste != null && !widget.waste!.isEmpty) ...[
          const SizedBox(height: 8),
          _WasteCard(summary: widget.waste!),
        ],
        const SizedBox(height: 14),
        TextField(
          key: const Key('fridge_search'),
          controller: _search,
          onChanged: (_) => setState(() {}),
          decoration: Ft.input(
            hint: 'Search groceries, dairy, produce...',
            icon: Icons.search,
          ).copyWith(fillColor: Colors.white),
        ),
        const SizedBox(height: 12),
        _FilterChips(
          items: widget.items,
          selected: _filter,
          onSelected: (f) => setState(() => _filter = f),
        ),
        const SizedBox(height: 16),
        if (widget.items.isEmpty)
          _EmptyFridge(onAddItem: widget.onAddItem)
        else if (visible.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: Text(
                'No items match your search.',
                style: TextStyle(color: Ft.muted),
              ),
            ),
          )
        else ...[
          if (attention.isNotEmpty) ...[
            const _SectionHeader(
              icon: Icons.warning_amber_rounded,
              iconColor: Ft.warn,
              title: 'Needs Attention',
              pill: FtPill(
                text: '$kExpiringSoonDays days or less',
                background: Ft.warnSoft,
                foreground: Ft.warn,
              ),
            ),
            for (final item in attention) _buildCard(item),
            const SizedBox(height: 10),
          ],
          if (fresh.isNotEmpty) ...[
            _SectionHeader(
              icon: Icons.check_circle,
              iconColor: Ft.green,
              title: 'Fresh & Stocked',
              pill: FtPill(
                text:
                    '${fresh.length} ${fresh.length == 1 ? 'item' : 'items'} good',
                background: Ft.greenSoft,
                foreground: Ft.greenDark,
              ),
            ),
            for (final item in fresh) _buildCard(item),
          ],
        ],
        const SizedBox(height: 16),
        if (widget.items.isNotEmpty)
          SizedBox(
            height: 50,
            child: ElevatedButton.icon(
              key: const Key('fridge_add_button'),
              onPressed: widget.onAddItem,
              icon: const Icon(Icons.add_circle_outline),
              label: const Text(
                'Scan or Add Item',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildCard(InventoryItem item) {
    return _ItemCard(
      key: Key('item_${item.key}'),
      item: item,
      imageFor: widget.imageFor,
      now: widget.now,
      onEaten: () => widget.onEaten(item),
      onEdit: () => _showEditSheet(item),
      onAddDate: () => _addDate(item),
      onDelete: () => widget.onDelete(item),
      onTossed: widget.onTossed == null ? null : () => widget.onTossed!(item),
    );
  }

  /// Lets the user fill in a missing date straight from the list (#16).
  Future<void> _addDate(InventoryItem item) async {
    final today = widget.now ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(today.year, today.month, today.day),
      firstDate: DateTime(today.year, today.month, today.day),
      lastDate: DateTime(2100),
      helpText: 'Expiration date',
    );
    if (picked != null) {
      widget.onUpdate(item, {'expiration': isoDate(picked)});
    }
  }

  Future<void> _showEditSheet(InventoryItem item) async {
    final changes = await showModalBottomSheet<Map<String, Object?>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _EditItemSheet(item: item),
    );
    if (changes != null) widget.onUpdate(item, changes);
  }
}

class _StatsRow extends StatelessWidget {
  const _StatsRow({required this.summary});

  final InventorySummary summary;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _StatCard(
            key: const Key('stat_total'),
            icon: Icons.inventory_2_outlined,
            value: '${summary.total}',
            label: 'TOTAL ITEMS',
            background: Colors.white,
            foreground: Ft.ink,
            accent: Ft.greenDark,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _StatCard(
            key: const Key('stat_expiring'),
            icon: Icons.warning_amber_rounded,
            value: '${summary.expiringSoon}',
            label: 'EXPIRING SOON',
            background: Ft.warnSoft,
            foreground: Ft.warn,
            accent: Ft.warn,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _StatCard(
            key: const Key('stat_fresh'),
            icon: Icons.eco_outlined,
            value: '${summary.freshPercent}%',
            label: 'FRESH SCORE',
            background: Ft.greenSoft,
            foreground: Ft.greenDark,
            accent: Ft.green,
          ),
        ),
      ],
    );
  }
}

/// "Last 30 days: 12 eaten, 3 thrown out. 80% used" (FR-14).
class _WasteCard extends StatelessWidget {
  const _WasteCard({required this.summary});

  final WasteSummary summary;

  @override
  Widget build(BuildContext context) {
    final good = summary.usedPercent >= 80;
    final text =
        'Last $kWasteWindowDays days: ${summary.text}. '
        '${summary.usedPercent}% used';
    return Semantics(
      container: true,
      label: text,
      excludeSemantics: true,
      child: Container(
        key: const Key('waste_summary'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(Ft.radiusSmall),
          boxShadow: Ft.cardShadow,
        ),
        child: Row(
          children: [
            Icon(
              good ? Icons.recycling : Icons.delete_outline,
              size: 20,
              color: good ? Ft.green : Ft.warn,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: const TextStyle(color: Ft.inkSoft, fontSize: 14),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    super.key,
    required this.icon,
    required this.value,
    required this.label,
    required this.background,
    required this.foreground,
    required this.accent,
  });

  final IconData icon;
  final String value;
  final String label;
  final Color background;
  final Color foreground;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: '$label: $value',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(Ft.radius),
          boxShadow: background == Colors.white ? Ft.cardShadow : null,
        ),
        child: Column(
          children: [
            Icon(icon, size: 18, color: accent),
            const SizedBox(height: 4),
            Text(
              value,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: foreground,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                color: foreground.withValues(alpha: 0.8),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterChips extends StatelessWidget {
  const _FilterChips({
    required this.items,
    required this.selected,
    required this.onSelected,
  });

  final List<InventoryItem> items;
  final InventoryFilter selected;
  final ValueChanged<InventoryFilter> onSelected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: InventoryFilter.values.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final filter = InventoryFilter.values[index];
          final count = items.where(filter.matches).length;
          final isSelected = filter == selected;
          return ChoiceChip(
            key: Key('filter_${filter.name}'),
            label: Text('${filter.label} ($count)'),
            selected: isSelected,
            onSelected: (_) => onSelected(filter),
            showCheckmark: false,
            selectedColor: Ft.greenDark,
            backgroundColor: Colors.white,
            side: BorderSide(color: isSelected ? Ft.greenDark : Ft.border),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(999),
            ),
            labelStyle: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: isSelected ? Colors.white : Ft.inkSoft,
            ),
          );
        },
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.pill,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final Widget pill;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, top: 4),
      child: Row(
        children: [
          Icon(icon, size: 18, color: iconColor),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Ft.sectionTitle,
            ),
          ),
          const SizedBox(width: 8),
          pill,
        ],
      ),
    );
  }
}

/// Colours for an item's status, from the hi-fi palette.
({Color fg, Color bg}) _statusColors(int? days) {
  if (days == null) return (fg: Ft.muted, bg: Ft.borderSoft);
  if (days <= 0) return (fg: Ft.danger, bg: Ft.dangerSoft);
  if (days <= kExpiringSoonDays) return (fg: Ft.warn, bg: Ft.warnSoft);
  return (fg: Ft.greenDark, bg: Ft.greenSoft);
}

IconData _typeIcon(String type) {
  switch (type) {
    case 'produce':
      return Icons.eco_outlined;
    case 'leftovers':
      return Icons.lunch_dining_outlined;
    default:
      return Icons.inventory_2_outlined;
  }
}

String _typeLabel(String type) {
  switch (type) {
    case 'produce':
      return 'Produce';
    case 'leftovers':
      return 'Leftovers';
    case 'barcode':
      return 'Packaged';
    default:
      return 'Item';
  }
}

class _ItemCard extends StatelessWidget {
  const _ItemCard({
    super.key,
    required this.item,
    required this.onEaten,
    required this.onEdit,
    required this.onAddDate,
    required this.onDelete,
    this.onTossed,
    this.imageFor,
    this.now,
  });

  final InventoryItem item;
  final ItemImage? imageFor;
  final DateTime? now;
  final VoidCallback onEaten;
  final VoidCallback onEdit;
  final VoidCallback onAddDate;
  final VoidCallback onDelete;
  final VoidCallback? onTossed;

  @override
  Widget build(BuildContext context) {
    final days = item.daysLeft(now: now);
    final colors = _statusColors(days);

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(Ft.radius),
          boxShadow: Ft.cardShadow,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(Ft.radius),
            onTap: onEdit,
            child: Padding(
              padding: const EdgeInsets.only(
                left: 12,
                top: 12,
                right: 2,
                bottom: 12,
              ),
              child: Row(
                children: [
                  _ItemThumb(
                    key: ValueKey('thumb_${item.key}_${item.barcode}'),
                    item: item,
                    imageFor: imageFor,
                    colors: colors,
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
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: Ft.ink,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 5),
                        // Status first, then what it is. The status takes at
                        // most 65% of the row, so large system fonts shorten
                        // its text instead of overflowing.
                        LayoutBuilder(
                          builder: (context, box) => Row(
                            children: [
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: box.maxWidth * 0.65,
                                ),
                                child: days == null
                                    ? _NeedsDateBadge(
                                        key: Key('needs_date_${item.key}'),
                                        onTap: onAddDate,
                                      )
                                    : FtPill(
                                        text: expiryLabel(days),
                                        background: colors.bg,
                                        foreground: colors.fg,
                                      ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  [
                                    if (days == null) expiryLabel(days),
                                    item.fullnessText,
                                    _typeLabel(item.type),
                                  ].join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: Ft.muted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: LinearProgressIndicator(
                            value: item.fullnessLevel,
                            minHeight: 5,
                            semanticsLabel: 'Fullness: ${item.fullnessText}',
                            backgroundColor: Ft.borderSoft,
                            color: colors.fg,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    key: Key('eaten_${item.key}'),
                    onPressed: onEaten,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      side: BorderSide.none,
                      backgroundColor: Ft.greenSoft,
                      foregroundColor: Ft.greenDark,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: Semantics(
                      label: 'Mark ${item.name} as eaten',
                      excludeSemantics: true,
                      child: const Text(
                        'Eaten',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  PopupMenuButton<String>(
                    key: Key('menu_${item.key}'),
                    tooltip: 'More options for ${item.name}',
                    icon: const Icon(Icons.more_vert, color: Ft.muted),
                    onSelected: (value) {
                      if (value == 'edit') onEdit();
                      if (value == 'tossed') onTossed?.call();
                      if (value == 'delete') onDelete();
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: 'edit', child: Text('Edit')),
                      if (onTossed != null)
                        PopupMenuItem(
                          key: Key('tossed_${item.key}'),
                          value: 'tossed',
                          child: const Text('Threw it out'),
                        ),
                      const PopupMenuItem(
                        value: 'delete',
                        child: Text('Delete (added by mistake)'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The item's picture: its product photo when one is known, otherwise an
/// icon for its type on the status colour.
class _ItemThumb extends StatefulWidget {
  const _ItemThumb({
    super.key,
    required this.item,
    required this.imageFor,
    required this.colors,
  });

  final InventoryItem item;
  final ItemImage? imageFor;
  final ({Color fg, Color bg}) colors;

  @override
  State<_ItemThumb> createState() => _ItemThumbState();
}

class _ItemThumbState extends State<_ItemThumb> {
  static const _size = 52.0;
  String? _url;

  @override
  void initState() {
    super.initState();
    widget.imageFor?.call(widget.item).then((url) {
      if (mounted && url != null) setState(() => _url = url);
    }, onError: (Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    final icon = Container(
      width: _size,
      height: _size,
      decoration: BoxDecoration(
        color: widget.colors.bg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Icon(_typeIcon(widget.item.type), color: widget.colors.fg),
    );
    final url = _url;
    if (url == null) return icon;
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Image.network(
        url,
        width: _size,
        height: _size,
        fit: BoxFit.cover,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => icon,
        loadingBuilder: (_, child, progress) => progress == null ? child : icon,
      ),
    );
  }
}

/// Tappable badge on an item with no date. Opens the date picker.
class _NeedsDateBadge extends StatelessWidget {
  const _NeedsDateBadge({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      button: true,
      onTap: onTap,
      label: 'Needs date. Tap to add an expiration date.',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: const Center(
            child: FtPill(
              text: 'Add date',
              background: Ft.warnSoft,
              foreground: Ft.warn,
              icon: Icons.edit_calendar_outlined,
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyFridge extends StatelessWidget {
  const _EmptyFridge({required this.onAddItem});

  final VoidCallback onAddItem;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(Ft.radius),
        border: Border.all(color: Ft.borderSoft),
      ),
      child: Column(
        children: [
          const Icon(Icons.kitchen_outlined, size: 48, color: Ft.green),
          const SizedBox(height: 10),
          const Text('Your fridge is empty', style: Ft.sectionTitle),
          const SizedBox(height: 4),
          const Text(
            'Scan a barcode or add produce to start tracking expiry dates.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Ft.muted, fontSize: 13),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            key: const Key('fridge_add_button'),
            onPressed: onAddItem,
            icon: const Icon(Icons.add_circle_outline),
            label: const Text('Scan or Add Item'),
          ),
        ],
      ),
    );
  }
}

/// Bottom sheet for correcting an item's name, fullness or date. Pops with
/// the changed fields, or null if cancelled.
class _EditItemSheet extends StatefulWidget {
  const _EditItemSheet({required this.item});

  final InventoryItem item;

  @override
  State<_EditItemSheet> createState() => _EditItemSheetState();
}

class _EditItemSheetState extends State<_EditItemSheet> {
  late final _name = TextEditingController(text: widget.item.name);
  late String _fullness = kFullnessOptions.contains(widget.item.fullness)
      ? widget.item.fullness
      : kFullnessOptions.first;
  late String _date = widget.item.expiration;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.tryParse(_date) ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) {
      setState(() => _date = picked.toIso8601String().split('T').first);
    }
  }

  void _save() {
    if (_name.text.trim().isEmpty) {
      setState(() => _error = 'Please enter an item name');
      return;
    }
    Navigator.pop(context, <String, Object?>{
      'name': _name.text.trim(),
      'fullness': _fullness,
      'expiration': _date,
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        16,
        20,
        20 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Ft.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text('Edit item', style: Ft.heading),
          const SizedBox(height: 16),
          const Text('Name', style: Ft.label),
          const SizedBox(height: 6),
          TextField(
            key: const Key('edit_name'),
            controller: _name,
            decoration: Ft.input(icon: Icons.edit_outlined),
          ),
          const SizedBox(height: 14),
          const Text('How full is it?', style: Ft.label),
          const SizedBox(height: 6),
          FullnessPicker(
            selected: _fullness,
            onChanged: (option) => setState(() => _fullness = option),
          ),
          const SizedBox(height: 14),
          const Text('Expiration Date', style: Ft.label),
          const SizedBox(height: 6),
          InkWell(
            onTap: _pickDate,
            borderRadius: BorderRadius.circular(Ft.radiusSmall),
            child: InputDecorator(
              decoration: Ft.input(icon: Icons.calendar_today_outlined),
              child: Text(_date.isEmpty ? 'Pick a date' : _date),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: const TextStyle(color: Ft.danger)),
          ],
          const SizedBox(height: 20),
          SizedBox(
            height: 50,
            child: ElevatedButton(
              key: const Key('edit_save'),
              onPressed: _save,
              child: const Text(
                'Save changes',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }
}
