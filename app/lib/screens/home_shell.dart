import 'package:flutter/material.dart';

import 'add_item_screen.dart';
import 'calendar_screen.dart';
import 'fridge_screen.dart';
import 'scan_screen.dart';
import 'shopping_list_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int currentIndex = 0;

  final pages = const [
    FridgeScreen(),
    AddItemScreen(),
    ShoppingListScreen(),
    CalendarScreen(),
  ];

  /// Opens the camera and reports the barcode it read.
  ///
  /// For now this only shows the number. Looking the product up and saving it
  /// to the inventory are the next steps for issue #13.
  Future<void> _scan() async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const ScanScreen()),
    );
    if (!mounted || code == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Scanned barcode: $code')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: pages[currentIndex],
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _scan,
        icon: const Icon(Icons.qr_code_scanner),
        label: const Text('Scan'),
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: currentIndex,
        type: BottomNavigationBarType.fixed,
        onTap: (index) => setState(() => currentIndex = index),
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.kitchen), label: "Fridge"),
          BottomNavigationBarItem(icon: Icon(Icons.add_circle_outline), label: "Add"),
          BottomNavigationBarItem(icon: Icon(Icons.shopping_cart), label: "Shopping"),
          BottomNavigationBarItem(icon: Icon(Icons.calendar_month), label: "Calendar"),
        ],
      ),
    );
  }
}
