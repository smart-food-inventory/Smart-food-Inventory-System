import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../services/offline_sync.dart';
import '../services/user_db.dart';
import '../theme/freshtrack.dart';
import '../utils/inventory.dart';
import '../utils/shopping.dart';
import '../widgets/freshtrack_chrome.dart';
import '../widgets/item_parts.dart';

/// Shopping list. This widget only connects Firebase to [ShoppingView];
/// everything visible lives in [ShoppingView] so it can be widget-tested
/// without a database.
class ShoppingListScreen extends StatelessWidget {
  const ShoppingListScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final fridge = userRef('fridge_items');
    final cart = userRef('shopping_cart');
    keepOffline(cart);

    return Scaffold(
      body: SafeArea(
        child: StreamBuilder(
          stream: fridge.onValue,
          builder: (context, fridgeSnap) => StreamBuilder(
            stream: cart.onValue,
            builder: (context, cartSnap) {
              if (!cartSnap.hasData && !cartSnap.hasError) {
                return const Center(child: CircularProgressIndicator());
              }
              return ShoppingView(
                items: itemsFromSnapshot(fridgeSnap.data?.snapshot.value),
                cart: cartFromSnapshot(cartSnap.data?.snapshot.value),
                imageFor: productPhoto,
                onAdd: (name) => cart.push().set({'name': name}),
                onToggle: (entry) =>
                    cart.child(entry.key).update({'bought': !entry.bought}),
                onRemove: (entry) => cart.child(entry.key).remove(),
              );
            },
          ),
        ),
      ),
    );
  }
}

typedef CartAction = void Function(CartEntry entry);

class ShoppingView extends StatefulWidget {
  const ShoppingView({
    super.key,
    required this.items,
    required this.cart,
    required this.onAdd,
    required this.onToggle,
    required this.onRemove,
    this.imageFor,
    this.now,
  });

  /// What's in the fridge, for "Buy again" and name suggestions.
  final List<InventoryItem> items;
  final List<CartEntry> cart;
  final ValueChanged<String> onAdd;
  final CartAction onToggle;
  final CartAction onRemove;
  final ItemImage? imageFor;
  final DateTime? now;

  @override
  State<ShoppingView> createState() => _ShoppingViewState();
}

class _ShoppingViewState extends State<ShoppingView> {
  final _field = TextEditingController();

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _add(String raw) {
    final name = raw.trim();
    if (name.isEmpty) return;
    final exists = widget.cart.any(
      (c) => c.name.toLowerCase() == name.toLowerCase(),
    );
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (exists) {
      messenger?.showSnackBar(
        SnackBar(content: Text('$name is already on your list')),
      );
    } else {
      widget.onAdd(name);
      messenger?.showSnackBar(
        SnackBar(
          content: Text('$name added to your list'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
    _field.clear();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final toBuy = widget.cart.where((c) => !c.bought).toList();
    final bought = widget.cart.where((c) => c.bought).toList();
    final rebuy = rebuySuggestions(widget.items, widget.cart, now: widget.now);

    // Names from the fridge that match what's being typed.
    final typed = _field.text.trim().toLowerCase();
    final matches = typed.isEmpty
        ? const <String>[]
        : {
            for (final i in widget.items)
              if (i.name.toLowerCase().contains(typed) &&
                  i.name.toLowerCase() != typed)
                i.name,
          }.take(4).toList();

    final subtitle = widget.cart.isEmpty
        ? 'Nothing to buy yet'
        : toBuy.isEmpty
        ? 'All ${bought.length} picked up'
        : '${toBuy.length} to buy'
              '${bought.isEmpty ? '' : ', ${bought.length} picked up'}';

    return ListView(
      key: const Key('shopping_list'),
      padding: const EdgeInsets.only(left: 16, top: 8, right: 16, bottom: 24),
      children: [
        const FreshTrackTopBar(),
        const SizedBox(height: 20),
        FtPageTitle(title: 'Shopping list', subtitle: subtitle),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('shopping_field'),
                controller: _field,
                textInputAction: TextInputAction.done,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) => setState(() {}),
                onSubmitted: _add,
                decoration: Ft.input(
                  hint: 'Add an item',
                  icon: Icons.add_shopping_cart_outlined,
                ).copyWith(fillColor: Colors.white),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 50,
              height: 50,
              child: IconButton.filled(
                key: const Key('shopping_add'),
                tooltip: 'Add to list',
                onPressed: () => _add(_field.text),
                style: IconButton.styleFrom(
                  backgroundColor: Ft.green,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(Ft.radiusSmall),
                  ),
                ),
                icon: const Icon(Icons.add),
              ),
            ),
          ],
        ),
        if (matches.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final name in matches)
                ActionChip(
                  label: Text(name),
                  onPressed: () => _add(name),
                  backgroundColor: Colors.white,
                  side: const BorderSide(color: Ft.border),
                ),
            ],
          ),
        ],
        if (rebuy.isNotEmpty) ...[
          const SizedBox(height: 16),
          FtSectionTitle(
            title: 'Buy again',
            trailing: Text(
              'From your fridge',
              style: const TextStyle(fontSize: 12.5, color: Ft.muted),
            ),
          ),
          SizedBox(
            height: 148,
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(context)
                  .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
              child: ListView.separated(
                key: const Key('shopping_rebuy'),
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                itemCount: rebuy.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, i) => _RebuyCard(
                  key: ValueKey('rebuy_${rebuy[i].item.key}'),
                  rebuy: rebuy[i],
                  now: widget.now,
                  imageFor: widget.imageFor,
                  onAdd: () => _add(rebuy[i].item.name),
                ),
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        if (widget.cart.isEmpty)
          const FtEmptyState(
            icon: Icons.shopping_basket_outlined,
            title: 'Your list is empty',
            message: 'Type an item above, or add one from your fridge.',
          )
        else ...[
          if (toBuy.isNotEmpty) ...[
            const FtSectionTitle(title: 'To buy'),
            for (final entry in toBuy) _row(entry),
          ],
          if (bought.isNotEmpty) ...[
            FtSectionTitle(
              title: 'Picked up',
              trailing: TextButton(
                key: const Key('shopping_clear'),
                onPressed: () {
                  for (final entry in bought) {
                    widget.onRemove(entry);
                  }
                },
                child: const Text('Clear'),
              ),
            ),
            for (final entry in bought) _row(entry),
          ],
        ],
      ],
    );
  }

  Widget _row(CartEntry entry) => _CartRow(
    key: ValueKey('cart_${entry.key}'),
    entry: entry,
    onToggle: () => widget.onToggle(entry),
    onRemove: () => widget.onRemove(entry),
  );
}

class _RebuyCard extends StatelessWidget {
  const _RebuyCard({
    super.key,
    required this.rebuy,
    required this.onAdd,
    this.imageFor,
    this.now,
  });

  final Rebuy rebuy;
  final VoidCallback onAdd;
  final ItemImage? imageFor;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final item = rebuy.item;
    final days = item.daysLeft(now: now);
    final urgent = rebuy.reason != RebuyReason.runningLow;
    return Semantics(
      button: true,
      label: 'Add ${item.name} to your list. ${rebuy.reason.label}.',
      excludeSemantics: true,
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(Ft.radius),
        child: InkWell(
          borderRadius: BorderRadius.circular(Ft.radius),
          onTap: onAdd,
          child: Container(
            width: 132,
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    ItemThumb(
                      key: ValueKey('thumb_${item.key}_${item.barcode}'),
                      item: item,
                      days: days,
                      imageFor: imageFor,
                      size: 44,
                    ),
                    const Spacer(),
                    Container(
                      width: 30,
                      height: 30,
                      decoration: const BoxDecoration(
                        color: Ft.greenSoft,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.add,
                        size: 18,
                        color: Ft.greenDark,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: Text(
                    item.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      height: 1.25,
                      fontWeight: FontWeight.w700,
                      color: Ft.ink,
                    ),
                  ),
                ),
                Text(
                  rebuy.reason.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: urgent ? Ft.danger : Ft.warn,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CartRow extends StatelessWidget {
  const _CartRow({
    super.key,
    required this.entry,
    required this.onToggle,
    required this.onRemove,
  });

  final CartEntry entry;
  final VoidCallback onToggle;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final done = entry.bought;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(Ft.radius),
        child: InkWell(
          borderRadius: BorderRadius.circular(Ft.radius),
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.only(left: 14, right: 2),
            child: Row(
              children: [
                Semantics(
                  checked: done,
                  label: done
                      ? '${entry.name}, picked up'
                      : '${entry.name}, to buy',
                  excludeSemantics: true,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: done ? Ft.green : Colors.transparent,
                      border: Border.all(
                        color: done ? Ft.green : Ft.mutedLight,
                        width: 2,
                      ),
                    ),
                    child: done
                        ? const Icon(Icons.check, size: 16, color: Colors.white)
                        : null,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Text(
                      entry.name,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: done ? Ft.muted : Ft.ink,
                        decoration: done ? TextDecoration.lineThrough : null,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  key: Key('cart_remove_${entry.key}'),
                  tooltip: 'Remove ${entry.name}',
                  onPressed: onRemove,
                  icon: const Icon(Icons.close, size: 20, color: Ft.muted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
