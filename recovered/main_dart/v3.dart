import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:table_calendar/table_calendar.dart';
import 'firebase_options.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  runApp(const SmartFridgeApp());
}

// ================= ROOT APP =================
class SmartFridgeApp extends StatelessWidget {
  const SmartFridgeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Smart Fridge',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.green),
        useMaterial3: true,
      ),
      home: const WelcomeScreen(),
    );
  }
}

// ================= WELCOME =================
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ElevatedButton(
          child: const Text("Enter App"),
          onPressed: () {
            Navigator.pushReplacement(
              context,
              MaterialPageRoute(builder: (_) => const HomeShell()),
            );
          },
        ),
      ),
    );
  }
}

// ================= MAIN SHELL =================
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: pages[currentIndex],
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: currentIndex,
        type: BottomNavigationBarType.fixed,
        onTap: (index) => setState(() => currentIndex = index),
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.kitchen), label: "Fridge"),
          BottomNavigationBarItem(icon: Icon(Icons.add), label: "Add"),
          BottomNavigationBarItem(icon: Icon(Icons.shopping_cart), label: "Shopping"),
          BottomNavigationBarItem(icon: Icon(Icons.calendar_month), label: "Calendar"),
        ],
      ),
    );
  }
}

// ================= FRIDGE =================
class FridgeScreen extends StatefulWidget {
  const FridgeScreen({super.key});

  @override
  State<FridgeScreen> createState() => _FridgeScreenState();
}

class _FridgeScreenState extends State<FridgeScreen> {

  int daysLeft(String expiration) {
    try {
      if (expiration.isEmpty || expiration == "PENDING") return 0;

      final exp = DateTime.parse(expiration);
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final expDate = DateTime(exp.year, exp.month, exp.day);

      return expDate.difference(today).inDays;
    } catch (_) {
      return 0;
    }
  }

  // ================= EDIT ITEM =================
  void showEditDialog(BuildContext context, Map item) {
    final nameController = TextEditingController(text: item["name"]);

    String selectedFullness = item["fullness"] ?? "🟢 Full";
    String selectedDate = item["expiration"] ?? "";

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: const Text("Edit Item"),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [

                  TextField(
                    controller: nameController,
                    decoration: const InputDecoration(labelText: "Name"),
                  ),

                  const SizedBox(height: 10),

                  DropdownButtonFormField<String>(
                    value: selectedFullness,
                    items: const [
                      DropdownMenuItem(value: "🟢 Full", child: Text("🟢 Full")),
                      DropdownMenuItem(value: "🟡 3/4", child: Text("🟡 3/4")),
                      DropdownMenuItem(value: "🟠 1/2", child: Text("🟠 1/2")),
                      DropdownMenuItem(value: "🔴 1/4", child: Text("🔴 1/4")),
                    ],
                    onChanged: (value) {
                      setState(() {
                        selectedFullness = value!;
                      });
                    },
                  ),

                  const SizedBox(height: 10),

                  ElevatedButton(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate:
                            DateTime.tryParse(selectedDate) ?? DateTime.now(),
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2100),
                      );

                      if (picked != null) {
                        setState(() {
                          selectedDate =
                              picked.toIso8601String().split("T")[0];
                        });
                      }
                    },
                    child: const Text("Pick Date"),
                  ),

                  const SizedBox(height: 10),

                  Text("Selected: $selectedDate"),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text("Cancel"),
                ),
                ElevatedButton(
                  onPressed: () {
                    FirebaseDatabase.instance
                        .ref("fridge_items/${item["key"]}")
                        .update({
                      "name": nameController.text,
                      "fullness": selectedFullness,
                      "expiration": selectedDate,
                    });

                    Navigator.pop(context);
                  },
                  child: const Text("Save"),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {

    final ref = FirebaseDatabase.instance.ref("fridge_items");
    final scanRef = FirebaseDatabase.instance.ref("scan_queue");

    return Scaffold(
      appBar: AppBar(title: const Text("Fridge Dashboard")),

      body: StreamBuilder(
        stream: ref.onValue,
        builder: (context, snapshot) {

          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }

          final data = snapshot.data!.snapshot.value;
          if (data == null) {
            return const Center(child: Text("No items yet"));
          }

          final items = Map<dynamic, dynamic>.from(data as Map);
          final scanRef = FirebaseDatabase.instance.ref("scan_queue");

          final list = items.entries.map((e) {
            final item = Map<String, dynamic>.from(e.value);
            item["key"] = e.key;
            item["daysLeft"] = daysLeft(item["expiration"] ?? "");
            return item;
          }).toList();

          list.sort((a, b) => a["daysLeft"].compareTo(b["daysLeft"]));

          return ListView.builder(
            itemCount: list.length,
            itemBuilder: (context, index) {

              final item = list[index];

              return Card(
                child: ListTile(
                  title: Text(item["name"] ?? ""),
                  subtitle: Text(
                    "${item["fullness"]}\nExpires: ${item["expiration"]}\nDays left: ${item["daysLeft"]}"
                  ),
                  onTap: () => showEditDialog(context, item),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete),
                    onPressed: () {
                      FirebaseDatabase.instance
                          .ref("fridge_items/${item["key"]}")
                          .remove();
                    },
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}



// ================= ADD ITEM =================
class AddItemScreen extends StatefulWidget {
  const AddItemScreen({super.key});

  @override
  State<AddItemScreen> createState() => _AddItemScreenState();
}

class _AddItemScreenState extends State<AddItemScreen> {
  int step = 0;
  String productName = "Scanned Item";
  String fullness = "";
  String expirationDate = "";

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Add Item")),
      body: Padding(padding: const EdgeInsets.all(20), child: buildStep()),
    );
  }

  Widget buildStep() {
    switch (step) {
      case 0: return scanStep();
      case 1: return fullnessStep();
      case 2: return expirationStep();
      case 3: return confirmStep();
      default: return const Text("Error");
    }
  }

  Widget scanStep() => Center(
    child: ElevatedButton(
      onPressed: () {
        setState(() {
          productName = "Milk (Mock Scan)";
          step = 1;
        });
      },
      child: const Text("Simulate Scan"),
    ),
  );

  Widget fullnessStep() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text("Item: $productName"),
        Wrap(
          spacing: 10,
          children: [
            fullnessBtn("🟢 Full"),
            fullnessBtn("🟡 3/4"),
            fullnessBtn("🟠 1/2"),
            fullnessBtn("🔴 1/4"),
          ],
        )
      ],
    );
  }

  Widget fullnessBtn(String v) => ElevatedButton(
    onPressed: () {
      setState(() {
        fullness = v;
        step = 2;
      });
    },
    child: Text(v),
  );

  Widget expirationStep() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text("Expires: $expirationDate"),
        ElevatedButton(
          onPressed: () async {
            final picked = await showDatePicker(
              context: context,
              initialDate: DateTime.now(),
              firstDate: DateTime(2020),
              lastDate: DateTime(2100),
            );
            if (picked != null) {
              setState(() {
                expirationDate = picked.toIso8601String().split("T")[0];
              });
            }
          },
          child: const Text("Pick Date"),
        ),
        ElevatedButton(onPressed: () => setState(() => step = 3), child: const Text("Next")),
      ],
    );
  }

  Widget confirmStep() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(productName),
        Text(fullness),
        Text(expirationDate),
        ElevatedButton(
          onPressed: () async {
            await FirebaseDatabase.instance.ref("fridge_items").push().set({
              "name": productName,
              "fullness": fullness,
              "expiration": expirationDate,
            });
            setState(() => step = 0);
          },
          child: const Text("Save"),
        ),
      ],
    );
  }
}


// ================= SHOPPING =================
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
    final fridgeRef = FirebaseDatabase.instance.ref("fridge_items");
    final cartRef = FirebaseDatabase.instance.ref("shopping_cart");

    return Scaffold(
      appBar: AppBar(title: const Text("Shopping List")),

      body: StreamBuilder(
        stream: fridgeRef.onValue,
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }

          final data = snapshot.data!.snapshot.value;
          if (data == null) {
            return const Center(child: Text("No items"));
          }

          final map = Map<dynamic, dynamic>.from(data as Map);
          final now = DateTime.now();

          final items = map.entries.map((e) {
            final item = Map<String, dynamic>.from(e.value);

            final exp = DateTime.tryParse(item["expiration"] ?? "");
            int daysLeft =
                exp != null ? exp.difference(now).inDays : 9999;

            item["daysLeft"] = daysLeft;
            item["key"] = e.key;

            return item;
          }).toList();

          final recommended = items.where((item) {
            return item["daysLeft"] <= 3;
          }).toList();

          final filtered = query.isEmpty
              ? items
              : items.where((item) {
                  return item["name"]
                      .toLowerCase()
                      .contains(query.toLowerCase());
                }).toList();

          return Column(
            children: [

              // ================= SEARCH BAR =================
              Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  children: [

                    TextField(
                      controller: searchController,
                      textInputAction: TextInputAction.done,

                      onSubmitted: (value) {
                        _addToCart(value, cartRef);
                      },

                      onChanged: (value) {
                        setState(() {
                          query = value;
                          showSuggestions = value.isNotEmpty;
                        });
                      },

                      onTap: () {
                        setState(() {
                          showSuggestions = true;
                        });
                      },

                      decoration: const InputDecoration(
                        labelText: "Search or add item (e.g. donuts)",
                        border: OutlineInputBorder(),
                      ),
                    ),

                    // ================= DROPDOWN =================
                    if (showSuggestions)
                      Container(
                        height: 120,
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.grey),
                        ),
                        child: ListView(
                          children: items
                              .where((item) => item["name"]
                                  .toLowerCase()
                                  .contains(query.toLowerCase()))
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
                          }).toList(),
                        ),
                      ),

                    const SizedBox(height: 10),

                    // ================= ADD BUTTON =================
                    ElevatedButton(
                      onPressed: () {
                        _addToCart(searchController.text, cartRef);
                      },
                      child: const Text("Add to Shopping List"),
                    ),
                  ],
                ),
              ),

              const Divider(),

              // ================= RECOMMENDED =================
              const Text("Recommended / Expired Items",
                  style: TextStyle(fontWeight: FontWeight.bold)),

              SizedBox(
                height: 150,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: recommended.map((item) {
                    String emoji = "🟢";
                    if (item["daysLeft"] <= 0) emoji = "🔴";
                    else if (item["daysLeft"] <= 2) emoji = "🟠";

                    return Card(
                      child: Container(
                        width: 180,
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text("$emoji ${item["name"]}"),
                            Text("Days left: ${item["daysLeft"]}"),
                            IconButton(
                              icon: const Icon(Icons.add_shopping_cart),
                              onPressed: () {
                                _addToCart(item["name"], cartRef);
                              },
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),

              const Divider(),

              // ================= CART =================
              const Text("Shopping Cart",
                  style: TextStyle(fontWeight: FontWeight.bold)),

              Expanded(
                child: StreamBuilder(
                  stream: cartRef.onValue,
                  builder: (context, snapshot) {
                    if (!snapshot.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }

                    final data = snapshot.data!.snapshot.value;

                    if (data == null) {
                      return const Center(child: Text("Cart is empty"));
                    }

                    final cartMap =
                        Map<dynamic, dynamic>.from(data as Map);

                    final cartItems = cartMap.entries.map((e) {
                      final item =
                          Map<String, dynamic>.from(e.value);
                      item["key"] = e.key;
                      return item;
                    }).toList();

                    return ListView(
                      children: cartItems.map((item) {
                        return ListTile(
                          title: Text(item["name"]),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete),
                            onPressed: () {
                              cartRef.child(item["key"]).remove();
                            },
                          ),
                        );
                      }).toList(),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  // ================= ADD TO CART FUNCTION =================
  void _addToCart(String value, DatabaseReference cartRef) {
    final text = value.trim();

    if (text.isEmpty) return;

    cartRef.push().set({
      "name": text,
    });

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



// ================= CALENDAR =================
class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key});

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  bool yearView = false;
  DateTime selectedDay = DateTime.now();
  DateTime focusedDay = DateTime.now();

  Map<DateTime, List<Map>> buildEvents(Map data) {
    Map<DateTime, List<Map>> events = {};

    data.forEach((k, v) {
      final item = Map<String, dynamic>.from(v);
      final exp = DateTime.tryParse(item["expiration"] ?? "");

      if (exp != null) {
        final d = DateTime(exp.year, exp.month, exp.day);
        events.putIfAbsent(d, () => []).add(item);
      }
    });

    return events;
  }

  @override
  Widget build(BuildContext context) {
    final ref = FirebaseDatabase.instance.ref("fridge_items");

    return Scaffold(
      appBar: AppBar(
        title: const Text("Calendar"),
        actions: [
          IconButton(
            icon: const Icon(Icons.calendar_view_month),
            onPressed: () => setState(() => yearView = !yearView),
          )
        ],
      ),
      body: StreamBuilder(
        stream: ref.onValue,
        builder: (context, snapshot) {
          if (!snapshot.hasData) return const CircularProgressIndicator();

          final data = snapshot.data!.snapshot.value;
          if (data == null) return const Text("No data");

          final map = Map<dynamic, dynamic>.from(data as Map);
          final events = buildEvents(map);

          // ===== YEAR VIEW =====
          if (yearView) {
            return GridView.builder(
              itemCount: 12,
              gridDelegate:
                  const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
              ),
              itemBuilder: (context, index) {
                final month = index + 1;

                return GestureDetector(
                  onTap: () {
                    setState(() {
                      yearView = false;
                      focusedDay = DateTime(DateTime.now().year, month, 1);
                    });
                  },
                  child: Card(
                    child: Center(child: Text("Month $month")),
                  ),
                );
              },
            );
          }

          // ===== NORMAL VIEW =====
          final selectedEvents =
              events[DateTime(selectedDay.year, selectedDay.month, selectedDay.day)] ?? [];

          // ===== UPCOMING SORTED =====
          final upcoming = events.entries.toList()
            ..sort((a, b) => a.key.compareTo(b.key));

          return Column(
            children: [
              TableCalendar(
                firstDay: DateTime.utc(2020),
                lastDay: DateTime.utc(2100),
                focusedDay: focusedDay,
                selectedDayPredicate: (day) =>
                    isSameDay(selectedDay, day),
                onDaySelected: (selected, focused) {
                  setState(() {
                    selectedDay = selected;
                    focusedDay = focused;
                  });
                },
                eventLoader: (day) =>
                    events[DateTime(day.year, day.month, day.day)] ?? [],
              ),

              const SizedBox(height: 10),

              // ===== SELECTED DAY ITEMS =====
              Expanded(
                child: ListView(
                  children: [
                    const Text("Selected Day Items:",
                        style: TextStyle(fontWeight: FontWeight.bold)),

                    ...selectedEvents.map((item) => ListTile(
                          title: Text(item["name"]),
                          subtitle:
                              Text("Expires: ${item["expiration"]}"),
                        )),

                    const Divider(),

                    const Text("Upcoming Expirations:",
                        style: TextStyle(fontWeight: FontWeight.bold)),

                    ...upcoming.take(5).expand((entry) {
                      return entry.value.map((item) => ListTile(
                            title: Text(item["name"]),
                            subtitle:
                                Text("Date: ${item["expiration"]}"),
                          ));
                    })
                  ],
                ),
              )
            ],
          );
        },
      ),
    );
  }
}
*/









































/*
                          GITHUB FIX ATTEMPT #1
