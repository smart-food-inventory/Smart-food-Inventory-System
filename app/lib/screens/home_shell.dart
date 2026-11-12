import 'package:flutter/material.dart';

import '../widgets/freshtrack_nav_bar.dart';
import '../widgets/offline_banner.dart';
import 'add_item_screen.dart';
import 'calendar_screen.dart';
import 'fridge_screen.dart';
import 'shopping_list_screen.dart';

/// Signed-in shell: the FreshTrack bottom bar with Fridge on the left, the
/// round Scan / Add button in the middle, and Shopping and Calendar on the
/// right, matching the slot layout in the hi-fi mockups.
///
/// Scan / Add used to be its own tab plus a separate floating Scan button.
/// In the design it is a single action that opens the Add to Fridge screen
/// on top of whatever tab you are on, so that is what it does here.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int currentIndex = 0;

  static const _items = [
    FtNavItem(icon: Icons.kitchen_outlined, label: 'Fridge'),
    FtNavItem(icon: Icons.shopping_cart_outlined, label: 'Shopping'),
    FtNavItem(icon: Icons.calendar_month_outlined, label: 'Calendar'),
  ];

  final pages = const [FridgeScreen(), ShoppingListScreen(), CalendarScreen()];

  void _openScanAdd() {
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const AddItemScreen()));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          const OfflineBanner(),
          Expanded(
            child: IndexedStack(index: currentIndex, children: pages),
          ),
        ],
      ),
      bottomNavigationBar: FreshTrackNavBar(
        items: _items,
        currentIndex: currentIndex,
        onTap: (index) => setState(() => currentIndex = index),
        onScanAdd: _openScanAdd,
      ),
    );
  }
}
