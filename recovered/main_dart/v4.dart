import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:table_calendar/table_calendar.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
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
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.kitchen, size: 80, color: Colors.green),
            const SizedBox(height: 20),
            const Text(
              "Smart Fridge",
              style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 40),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                padding: EdgeInsets.symmetric(horizontal: 40, vertical: 15),
              ),
              onPressed: () {
                Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(builder: (_) => const HomeShell()),
                );
              },
              child: const Text("Enter App", style: TextStyle(fontSize: 16)),
            ),
          ],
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
class FridgeScreen extends StatelessWidget {
  const FridgeScreen({super.key});

  int daysLeft(String expiration) {
    try {
      if (expiration.isEmpty || expiration == "PENDING") return 999;
      final exp = DateTime.parse(expiration);
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final expDate = DateTime(exp.year, exp.month, exp.day);
      return expDate.difference(today).inDays;
    } catch (_) {
      return 999;
    }
  }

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
              title: const Text("✏️ Edit Item"),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // ===== NAME =====
                    TextField(
                      controller: nameController,
                      decoration: const InputDecoration(
                        labelText: "Item Name",
                        border: OutlineInputBorder(),
                      ),
                    ),

                    const SizedBox(height: 15),

                    // ===== FULLNESS DROPDOWN =====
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
                      decoration: const InputDecoration(
                        labelText: "Fullness Level",
                        border: OutlineInputBorder(),
                      ),
                    ),

                    const SizedBox(height: 15),

                    // ===== DATE PICKER BUTTON =====
                    ElevatedButton.icon(
                      icon: const Icon(Icons.calendar_today),
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: DateTime.tryParse(selectedDate) ?? DateTime.now(),
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2100),
                        );

                        if (picked != null) {
                          setState(() {
                            selectedDate = picked.toIso8601String().split("T")[0];
                          });
                        }
                      },
                      label: const Text("Pick Expiration Date"),
                    ),

                    const SizedBox(height: 15),

                    if (selectedDate.isNotEmpty)
                      Container(
                        padding: EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.blue.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.blue),
                        ),
                        child: Text(
                          "Selected: $selectedDate",
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                        ),
                      ),
                  ],
                ),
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
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text("✅ Item updated!")),
                    );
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

    return Scaffold(
      appBar: AppBar(
        title: const Text("🧊 Fridge Dashboard"),
        elevation: 0,
      ),
      body: StreamBuilder(
        stream: ref.onValue,
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }

          final data = snapshot.data!.snapshot.value;
          if (data == null) {
            return const Center(
              child: Text("No items yet\nTap + to add items"),
            );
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
              String statusEmoji = "🟢";

              if (item["daysLeft"] <= 0) {
                statusEmoji = "🔴";
              } else if (item["daysLeft"] <= 2) {
                statusEmoji = "🟠";
              } else if (item["daysLeft"] <= 5) {
                statusEmoji = "🟡";
              }

              return Card(
                margin: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: ListTile(
                  leading: Text(statusEmoji, style: TextStyle(fontSize: 24)),
                  title: Text(
                    item["name"] ?? "Unknown",
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item["fullness"] ?? ""),
                      Text(
                        "Expires: ${item["expiration"] ?? "N/A"} (${item["daysLeft"]} days)",
                        style: TextStyle(
                          color: item["daysLeft"] <= 0 ? Colors.red : Colors.grey,
                        ),
                      ),
                    ],
                  ),
                  onTap: () => showEditDialog(context, item),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete, color: Colors.red),
                    onPressed: () {
                      FirebaseDatabase.instance.ref("fridge_items/${item["key"]}").remove();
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
  bool isOCRLoading = false;
  String ocrError = "";
  String pythonServerIP = "192.168.4.29"; // CHANGE THIS TO YOUR PC IP

  // =========================================
  // SCAN EXPIRATION DATE (OCR)
  // =========================================
  Future<void> scanExpirationDate() async {
    setState(() {
      isOCRLoading = true;
      ocrError = "";
    });

    try {
      print("🔍 Calling OCR on: http://$pythonServerIP:5000/ocr");

      final response = await http
          .post(
            Uri.parse('http://$pythonServerIP:5000/ocr'),
            headers: {'Content-Type': 'application/json'},
          )
          .timeout(const Duration(seconds: 40));

      print("📩 Response status: ${response.statusCode}");
      print("📩 Response body: ${response.body}");

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);

        if (data['success'] == true) {
          setState(() {
            expirationDate = data['date'] ?? "";
            isOCRLoading = false;
            step = 2;
          });

          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text("✅ Date found: ${data['date']}"),
              backgroundColor: Colors.green,
            ),
          );
        } else {
          setState(() {
            ocrError = data['message'] ?? "OCR failed - try again";
            isOCRLoading = false;
          });

          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text("❌ ${data['message']}"),
              backgroundColor: Colors.orange,
            ),
          );
        }
      } else {
        setState(() {
          ocrError = "Server error: ${response.statusCode}";
          isOCRLoading = false;
        });
      }
    } on http.ClientException catch (e) {
      setState(() {
        ocrError =
            "❌ Connection Failed!\n\nMake sure:\n1. Python backend is running\n2. IP is correct: $pythonServerIP\n3. Port 5000 is open\n\nError: ${e.message}";
        isOCRLoading = false;
      });
    } catch (e) {
      setState(() {
        ocrError = "Connection error: $e";
        isOCRLoading = false;
      });
    }
  }

  // =========================================
  // BUILD CURRENT STEP
  // =========================================
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("➕ Add Item"),
        elevation: 0,
      ),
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

  // =========================================
  // STEP 0: SCAN BARCODE
  // =========================================
  Widget scanStep() => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Icon(Icons.qr_code, size: 100, color: Colors.blue),
      SizedBox(height: 30),
      Text(
        "Step 1: Scan Barcode",
        style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
      ),
      SizedBox(height: 20),
      Text(
        "Place item barcode in front of scanner",
        style: TextStyle(fontSize: 14, color: Colors.grey),
        textAlign: TextAlign.center,
      ),
      SizedBox(height: 40),
      ElevatedButton.icon(
        onPressed: () {
          setState(() {
            productName = "Milk (Mock Scan)";
            step = 1;
          });
        },
        icon: Icon(Icons.check_circle),
        label: Text("Barcode Scanned"),
        style: ElevatedButton.styleFrom(
          padding: EdgeInsets.symmetric(horizontal: 30, vertical: 15),
        ),
      ),
      SizedBox(height: 20),
      Text(
        "For real scanning: ESP32 barcode scanner reads automatically",
        style: TextStyle(fontSize: 12, color: Colors.grey, fontStyle: FontStyle.italic),
        textAlign: TextAlign.center,
      ),
    ],
  );

  // =========================================
  // STEP 1: SELECT FULLNESS
  // =========================================
  Widget fullnessStep() => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Text(
        "Step 2: Item Fullness",
        style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
      ),
      SizedBox(height: 10),
      Container(
        padding: EdgeInsets.all(15),
        decoration: BoxDecoration(
          color: Colors.blue.shade50,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          "📦 $productName",
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
      ),
      SizedBox(height: 40),
      Text(
        "How full is this item?",
        style: TextStyle(fontSize: 14, color: Colors.grey),
      ),
      SizedBox(height: 30),
      Wrap(
        spacing: 15,
        runSpacing: 15,
        children: [
          fullnessBtn("🟢 Full"),
          fullnessBtn("🟡 3/4"),
          fullnessBtn("🟠 1/2"),
          fullnessBtn("🔴 1/4"),
        ],
      )
    ],
  );

  Widget fullnessBtn(String v) => ElevatedButton(
    onPressed: () {
      setState(() {
        fullness = v;
        step = 2;
      });
    },
    style: ElevatedButton.styleFrom(
      padding: EdgeInsets.symmetric(horizontal: 25, vertical: 15),
    ),
    child: Text(v, style: TextStyle(fontSize: 16)),
  );

  // =========================================
  // STEP 2: SCAN EXPIRATION DATE
  // =========================================
  Widget expirationStep() => SingleChildScrollView(
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          "Step 3: Expiration Date",
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
        ),
        SizedBox(height: 40),

        // ===== OCR BUTTON =====
        Container(
          padding: EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.blue.shade50,
            borderRadius: BorderRadius.circular(15),
            border: Border.all(color: Colors.blue, width: 2),
          ),
          child: Column(
            children: [
              Text(
                "Option 1: Use OCR",
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              SizedBox(height: 15),
              ElevatedButton.icon(
                icon: isOCRLoading
                    ? SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation(Colors.white),
                        ),
                      )
                    : Icon(Icons.camera_alt),
                onPressed: isOCRLoading ? null : scanExpirationDate,
                label: Text(isOCRLoading ? "Scanning..." : "📷 Scan with Camera"),
                style: ElevatedButton.styleFrom(
                  padding: EdgeInsets.symmetric(horizontal: 25, vertical: 12),
                  backgroundColor: Colors.blue,
                ),
              ),
            ],
          ),
        ),

        SizedBox(height: 20),

        // ===== ERROR MESSAGE =====
        if (ocrError.isNotEmpty)
          Container(
            padding: EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: Colors.red.shade100,
              border: Border.all(color: Colors.red),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              ocrError,
              style: TextStyle(
                color: Colors.red.shade900,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),

        SizedBox(height: 20),

        // ===== MANUAL ENTRY =====
        Container(
          padding: EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.grey.shade100,
            borderRadius: BorderRadius.circular(15),
          ),
          child: Column(
            children: [
              Text(
                "Option 2: Enter Manually",
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              SizedBox(height: 15),
              if (expirationDate.isNotEmpty)
                Container(
                  padding: EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.green.shade100,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    "📅 Selected: $expirationDate",
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: Colors.green.shade900,
                    ),
                  ),
                ),
              SizedBox(height: 12),
              ElevatedButton.icon(
                icon: Icon(Icons.calendar_today),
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
                label: const Text("Pick Date"),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.orange,
                ),
              ),
            ],
          ),
        ),

        SizedBox(height: 30),

        // ===== NEXT BUTTON =====
        ElevatedButton.icon(
          icon: Icon(Icons.arrow_forward),
          onPressed: expirationDate.isEmpty ? null : () => setState(() => step = 3),
          label: Text("Next"),
          style: ElevatedButton.styleFrom(
            padding: EdgeInsets.symmetric(horizontal: 40, vertical: 15),
          ),
        ),
      ],
    ),
  );

  // =========================================
  // STEP 3: CONFIRM
  // =========================================
  Widget confirmStep() => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Text(
        "Step 4: Confirm",
        style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
      ),
      SizedBox(height: 40),
      Card(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              confirmRow("📦 Item", productName),
              Divider(),
              confirmRow("📊 Fullness", fullness),
              Divider(),
              confirmRow("📅 Expires", expirationDate),
            ],
          ),
        ),
      ),
      SizedBox(height: 40),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          ElevatedButton.icon(
            icon: Icon(Icons.edit),
            onPressed: () => setState(() => step = 0),
            label: Text("Edit"),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.grey,
            ),
          ),
          SizedBox(width: 20),
          ElevatedButton.icon(
            icon: Icon(Icons.check_circle),
            onPressed: () async {
              await FirebaseDatabase.instance.ref("fridge_items").push().set({
                "name": productName,
                "fullness": fullness,
                "expiration": expirationDate,
              });

              setState(() => step = 0);

              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text("✅ Item saved!"),
                  backgroundColor: Colors.green,
                ),
              );
            },
            label: Text("Save"),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.green,
            ),
          ),
        ],
      ),
    ],
  );

  Widget confirmRow(String label, String value) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      Text(label, style: TextStyle(fontWeight: FontWeight.bold)),
      Text(value, style: TextStyle(fontSize: 14)),
    ],
  );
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
      appBar: AppBar(
        title: const Text("🛒 Shopping List"),
        elevation: 0,
      ),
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
            int daysLeft = exp != null ? exp.difference(now).inDays : 9999;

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
                        labelText: "Search or add item",
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.search),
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
                          children: filtered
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
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 15),
                child: Text(
                  "⏰ Recommended / Expired Items",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),
              ),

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
                            Text(
                              "$emoji ${item["name"]}",
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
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
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 15),
                child: Text(
                  "🛍️ Shopping Cart",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),
              ),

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

                    final cartMap = Map<dynamic, dynamic>.from(data as Map);

                    final cartItems = cartMap.entries.map((e) {
                      final item = Map<String, dynamic>.from(e.value);
                      item["key"] = e.key;
                      return item;
                    }).toList();

                    return ListView(
                      children: cartItems.map((item) {
                        return ListTile(
                          title: Text(item["name"]),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete, color: Colors.red),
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
        content: Text("✅ Added to cart"),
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
        title: const Text("📅 Calendar"),
        elevation: 0,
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
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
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
          final upcoming = events.entries.toList()..sort((a, b) => a.key.compareTo(b.key));

          return Column(
            children: [
              TableCalendar(
                firstDay: DateTime.utc(2020),
                lastDay: DateTime.utc(2100),
                focusedDay: focusedDay,
                selectedDayPredicate: (day) => isSameDay(selectedDay, day),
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
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 15),
                      child: Text(
                        "Selected Day Items:",
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),

                    ...selectedEvents.map((item) => ListTile(
                          title: Text(item["name"]),
                          subtitle: Text("Expires: ${item["expiration"]}"),
                        )),

                    const Divider(),

                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 15),
                      child: Text(
                        "Upcoming Expirations:",
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),

                    ...upcoming.take(5).expand((entry) {
                      return entry.value.map((item) => ListTile(
                            title: Text(item["name"]),
                            subtitle: Text("Date: ${item["expiration"]}"),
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






































//Presentation - demo ~ FINAL ATTEMPT

