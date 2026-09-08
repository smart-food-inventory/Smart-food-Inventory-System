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

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int currentIndex = 0;

  final pages = [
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
        onTap: (index) {
          setState(() => currentIndex = index);
        },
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
class FridgeScreen extends StatelessWidget {
  FridgeScreen({super.key});

  int daysLeft(String expiration) {
    try {
      if (expiration.isEmpty) return 0;

      final exp = DateTime.parse(expiration);
      final now = DateTime.now();

      final today = DateTime(now.year, now.month, now.day);
      final expDate = DateTime(exp.year, exp.month, exp.day);

      return expDate.difference(today).inDays;
    } catch (e) {
      return 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ref = FirebaseDatabase.instance.ref("fridge_items");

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
                    "Expires: ${item["expiration"]}\nDays left: ${item["daysLeft"]}",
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
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: buildStep(),
      ),
    );
  }

  Widget buildStep() {
    switch (step) {
      case 0:
        return scanStep();
      case 1:
        return fullnessStep();
      case 2:
        return expirationStep();
      case 3:
        return confirmStep();
      default:
        return const Text("Error");
    }
  }

  Widget scanStep() {
    return Center(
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
  }

  Widget fullnessStep() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text("Item: $productName"),
        const SizedBox(height: 20),
        Wrap(
          spacing: 10,
          children: [
            fullnessBtn("🟢 Full"),
            fullnessBtn("🟡 3/4"),
            fullnessBtn("🟠 1/2"),
            fullnessBtn("🔴 1/4"),
          ],
        ),
      ],
    );
  }

  Widget fullnessBtn(String value) {
    return ElevatedButton(
      onPressed: () {
        setState(() {
          fullness = value;
          step = 2;
        });
      },
      child: Text(value),
    );
  }

  Widget expirationStep() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text("Selected: $expirationDate"),
        const SizedBox(height: 20),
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
          child: const Text("Pick Expiration Date"),
        ),
        const SizedBox(height: 20),
        ElevatedButton(
          onPressed: () => setState(() => step = 3),
          child: const Text("Next"),
        ),
      ],
    );
  }

  Widget confirmStep() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text("Item: $productName"),
        Text("Fullness: $fullness"),
        Text("Expires: $expirationDate"),
        const SizedBox(height: 20),
        ElevatedButton(
          onPressed: () async {
            final ref = FirebaseDatabase.instance.ref("fridge_items");

            await ref.push().set({
              "name": productName,
              "fullness": fullness,
              "expiration": expirationDate,
              "created": DateTime.now().toIso8601String(),
            });

            setState(() => step = 0);
          },
          child: const Text("Save Item"),
        ),
      ],
    );
  }
}

// ================= SHOPPING =================
class ShoppingListScreen extends StatelessWidget {
  const ShoppingListScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ref = FirebaseDatabase.instance.ref("fridge_items");

    return Scaffold(
      appBar: AppBar(title: const Text("Shopping List")),
      body: StreamBuilder(
        stream: ref.onValue,
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }

          final data = snapshot.data!.snapshot.value;

          if (data == null) {
            return const Center(child: Text("No items"));
          }

          final items = Map<dynamic, dynamic>.from(data as Map);
          final now = DateTime.now();

          final expired = items.entries.where((e) {
            final item = Map<String, dynamic>.from(e.value);
            final exp = DateTime.tryParse(item["expiration"] ?? "");
            if (exp == null) return false;
            return exp.isBefore(now);
          }).toList();

          if (expired.isEmpty) {
            return const Center(child: Text("No expired items 🎉"));
          }

          return ListView.builder(
            itemCount: expired.length,
            itemBuilder: (context, index) {
              final item = Map<String, dynamic>.from(expired[index].value);

              return ListTile(
                title: Text(item["name"] ?? ""),
                subtitle: Text("Expired: ${item["expiration"]}"),
              );
            },
          );
        },
      ),
    );
  }
}

// ================= CALENDAR =================
class CalendarScreen extends StatelessWidget {
  const CalendarScreen({super.key});

  Map<DateTime, List<String>> buildEvents(Map data) {
    Map<DateTime, List<String>> events = {};

    data.forEach((key, value) {
      final item = Map<String, dynamic>.from(value);
      final exp = DateTime.tryParse(item["expiration"] ?? "");

      if (exp != null) {
        final date = DateTime(exp.year, exp.month, exp.day);

        if (events[date] == null) {
          events[date] = [];
        }

        events[date]!.add(item["name"]);
      }
    });

    return events;
  }

  @override
  Widget build(BuildContext context) {
    final ref = FirebaseDatabase.instance.ref("fridge_items");

    return Scaffold(
      appBar: AppBar(title: const Text("Calendar")),
      body: StreamBuilder(
        stream: ref.onValue,
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }

          final data = snapshot.data!.snapshot.value;

          if (data == null) {
            return const Center(child: Text("No data"));
          }

          final map = Map<dynamic, dynamic>.from(data as Map);
          final events = buildEvents(map);

          return TableCalendar(
            firstDay: DateTime.utc(2020, 1, 1),
            lastDay: DateTime.utc(2100, 12, 31),
            focusedDay: DateTime.now(),
            eventLoader: (day) {
              return events[DateTime(day.year, day.month, day.day)] ?? [];
            },
          );
        },
      ),
    );
  }
}
*/






















/*

