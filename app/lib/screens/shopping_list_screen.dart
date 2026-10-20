import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';

import '../services/user_db.dart';

class ShoppingListScreen extends StatefulWidget {
  const ShoppingListScreen({super.key});

  @override
  State<ShoppingListScreen> createState() => _ShoppingListScreenState();
}

class _ShoppingListScreenState extends State<ShoppingListScreen> {
  final TextEditingController searchController = TextEditingController();
  String query = "";
  bool showSuggestions = false;

  @override
  Widget build(BuildContext context) {
    final fridgeRef = userRef("fridge_items");
    final cartRef = userRef("shopping_cart");

    return Scaffold(
      appBar: AppBar(title: const Text("🛒 Shopping List")),
      body: StreamBuilder(
        stream: fridgeRef.onValue,
        builder: (context, fridgeSnapshot) {
          if (!fridgeSnapshot.hasData)
            return const Center(child: CircularProgressIndicator());

          final fridgeData = fridgeSnapshot.data!.snapshot.value;
          if (fridgeData == null) return const Center(child: Text("No items"));

          final map = Map<dynamic, dynamic>.from(fridgeData as Map);
          final now = DateTime.now();

          final items = map.entries.map((e) {
            final item = Map<String, dynamic>.from(e.value);
            final exp = DateTime.tryParse(item["expiration"] ?? "");
            int daysLeft = exp != null ? exp.difference(now).inDays : 9999;
            item["daysLeft"] = daysLeft;
            item["key"] = e.key;
            return item;
          }).toList();

          // Get cart items to exclude from suggestions
          return StreamBuilder(
            stream: cartRef.onValue,
            builder: (context, cartSnapshot) {
              Set<String> cartItemNames = {};
              List<Map<String, dynamic>> cartItems = [];

              if (cartSnapshot.hasData &&
                  cartSnapshot.data!.snapshot.value != null) {
                final cartData = Map<dynamic, dynamic>.from(
                  cartSnapshot.data!.snapshot.value as Map,
                );
                cartItemNames = cartData.values
                    .map((item) => (item as Map)['name'] as String)
                    .toSet();

                cartItems = cartData.entries.map((e) {
                  final item = Map<String, dynamic>.from(e.value);
                  item["key"] = e.key;
                  return item;
                }).toList();
              }

              // Get recommended items (excluding those in cart)
              final recommended = items.where((item) {
                bool isLowFullness =
                    item["fullness"] == "🌒 1/4" ||
                    item["fullness"] == "🌓 1/2" ||
                    item["fullness"] == "🌑 Empty";
                bool isExpiringSoon =
                    item["daysLeft"] <= 3 && item["daysLeft"] > 0;
                bool isExpired = item["daysLeft"] <= 0;
                bool notInCart = !cartItemNames.contains(item["name"]);

                return (isLowFullness || isExpiringSoon || isExpired) &&
                    notInCart;
              }).toList();

              recommended.sort(
                (a, b) => a["daysLeft"].compareTo(b["daysLeft"]),
              );

              return Column(
                children: [
                  // Search Bar
                  Padding(
                    padding: const EdgeInsets.all(15),
                    child: Column(
                      children: [
                        TextField(
                          controller: searchController,
                          decoration: InputDecoration(
                            hintText: "Add item or search",
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                            prefixIcon: const Icon(Icons.search),
                          ),
                          onChanged: (value) {
                            setState(() {
                              query = value;
                              showSuggestions = value.isNotEmpty;
                            });
                          },
                          onTap: () => setState(() => showSuggestions = true),
                        ),

                        // Suggestions Dropdown
                        if (showSuggestions)
                          Container(
                            height: 120,
                            margin: const EdgeInsets.only(top: 8),
                            decoration: BoxDecoration(
                              border: Border.all(color: Colors.grey),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: ListView(
                              children: items
                                  .where(
                                    (item) => item["name"]
                                        .toLowerCase()
                                        .contains(query.toLowerCase()),
                                  )
                                  .take(5)
                                  .map((item) {
                                    return ListTile(
                                      title: Text(item["name"]),
                                      onTap: () {
                                        setState(() {
                                          searchController.text = item["name"];
                                          query = item["name"];
                                          showSuggestions = false;
                                        });
                                      },
                                    );
                                  })
                                  .toList(),
                            ),
                          ),

                        const SizedBox(height: 10),

                        // Add to list Button
                        ElevatedButton(
                          onPressed: () =>
                              _addToCart(searchController.text, cartRef),
                          child: const Text("Add to List"),
                        ),
                      ],
                    ),
                  ),

                  const Divider(),

                  // Suggested Items / Expiring Soon popup
                  if (recommended.isNotEmpty)
                    Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 15,
                            vertical: 10,
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              "Suggested Items / Expiring Soon ⏳(${recommended.length})",
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          height: 150,
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 15),
                            children: recommended.map((item) {
                              Color cardColor = Colors.green.shade50;
                              if (item["daysLeft"] <= 0) {
                                cardColor = Colors.red.shade50;
                              } else if (item["daysLeft"] <= 2) {
                                cardColor = Colors.orange.shade50;
                              }

                              return Card(
                                margin: const EdgeInsets.only(right: 10),
                                color: cardColor,
                                child: Container(
                                  width: 140,
                                  padding: const EdgeInsets.all(10),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.start,
                                    children: [
                                      Text(
                                        item["fullness"] ?? "?",
                                        style: const TextStyle(fontSize: 16),
                                      ),
                                      const SizedBox(height: 6),
                                      Expanded(
                                        child: Text(
                                          item["name"],
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 12,
                                          ),
                                          textAlign: TextAlign.center,
                                          maxLines: 3,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      if (item["daysLeft"] <= 0)
                                        const Text(
                                          "Expired",
                                          style: TextStyle(
                                            fontSize: 10,
                                            color: Colors.red,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        )
                                      else if (item["daysLeft"] <= 2)
                                        Text(
                                          "${item["daysLeft"]} days",
                                          style: const TextStyle(
                                            fontSize: 10,
                                            color: Colors.orange,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        )
                                      else
                                        Text(
                                          "${item["daysLeft"]} days",
                                          style: const TextStyle(
                                            fontSize: 10,
                                            color: Colors.amber,
                                          ),
                                        ),
                                      const SizedBox(height: 6),
                                      SizedBox(
                                        width: double.infinity,
                                        height: 32,
                                        child: ElevatedButton(
                                          onPressed: () =>
                                              _addToCart(item["name"], cartRef),
                                          style: ElevatedButton.styleFrom(
                                            padding: EdgeInsets.zero,
                                          ),
                                          child: const Text(
                                            "Add",
                                            style: TextStyle(fontSize: 11),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                        const Divider(),
                      ],
                    ),

                  // Shopping Cart
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 15, vertical: 10),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        "Shopping Cart",
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),

                  Expanded(
                    child: cartItems.isEmpty
                        ? const Center(child: Text("Cart is empty"))
                        : ListView(
                            padding: const EdgeInsets.symmetric(horizontal: 15),
                            children: cartItems.map((item) {
                              return Card(
                                margin: const EdgeInsets.symmetric(vertical: 5),
                                child: ListTile(
                                  leading: const Text(
                                    "→",
                                    style: TextStyle(
                                      fontSize: 16,
                                      color: Colors.grey,
                                    ),
                                  ),
                                  title: Text(item["name"]),
                                  trailing: IconButton(
                                    icon: const Icon(Icons.delete, size: 18),
                                    onPressed: () {
                                      cartRef.child(item["key"]).remove();
                                    },
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  void _addToCart(String value, DatabaseReference cartRef) {
    final text = value.trim();
    if (text.isEmpty) return;

    cartRef.push().set({"name": text});
    searchController.clear();

    setState(() {
      query = "";
      showSuggestions = false;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text("Added to cart"),
        duration: Duration(seconds: 1),
      ),
    );
  }
}
