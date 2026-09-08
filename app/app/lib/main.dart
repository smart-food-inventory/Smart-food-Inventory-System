





































//Presentation - demo ~ FINAL ATTEMPT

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

// ************** Root App **************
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

// ************** Welcome Screen **************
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
            const Text('Smart Fridge', style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold)),
            const SizedBox(height: 40),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 15),
              ),
              onPressed: () {
                Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(builder: (_) => const HomeShell()),
                );
              },
              child: const Text('Enter App', style: TextStyle(fontSize: 16)),
            ),
          ],
        ),
      ),
    );
  }
}

// ***************** Main Shell ***************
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
          BottomNavigationBarItem(icon: Icon(Icons.add_circle_outline), label: "Add"),
          BottomNavigationBarItem(icon: Icon(Icons.shopping_cart), label: "Shopping"),
          BottomNavigationBarItem(icon: Icon(Icons.calendar_month), label: "Calendar"),
        ],
      ),
    );
  }
}

// ************ Fridge Screen ***************
class FridgeScreen extends StatelessWidget {
  const FridgeScreen({super.key});

  int daysLeft(String expiration) {
    try {
      if (expiration.isEmpty) return 0;
      final exp = DateTime.parse(expiration);
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final expDate = DateTime(exp.year, exp.month, exp.day);
      return expDate.difference(today).inDays;
    } catch (_) {
      return 0;     //treat as "unknwown/fresh"
    }
  }

  void showEditDialog(BuildContext context, Map item) {
    final nameController = TextEditingController(text: item["name"]);
    String selectedFullness = item["fullness"] ?? "🌕 Full";   
    const validFullness = [      //delete 3443-4353
  "🌕 Full",
  "🌔 3/4",
  "🌓 1/2",
  "🌒 1/4",
  "🌑 Empty",
];

if (!validFullness.contains(selectedFullness)) {
  selectedFullness = "🌕 Full";
}
    String selectedDate = item["expiration"] ?? "";

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: const Text("Edit Item"),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameController,
                      decoration: const InputDecoration(labelText: "Name"),
                    ),
                    const SizedBox(height: 15),
                    DropdownButtonFormField<String>(
                      value: selectedFullness,
                      items: const [
                        DropdownMenuItem(value: "🌕 Full", child: Text("🌕 Full")),
                        DropdownMenuItem(value: "🌔 3/4", child: Text("🌔 3/4")),
                        DropdownMenuItem(value: "🌓 1/2", child: Text("🌓 1/2")),
                        DropdownMenuItem(value: "🌒 1/4", child: Text("🌒 1/4")),
                        DropdownMenuItem(value: "🌑 Expired", child: Text("🌑 Expired")),
                      ],
                      onChanged: (value) {
                        setState(() {
                          selectedFullness = value!;
                        });
                      },
                      decoration: const InputDecoration(labelText: "Fullness"),
                    ),
                    const SizedBox(height: 15),
                    ElevatedButton(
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
                      child: const Text("Pick Date"),
                    ),
                    const SizedBox(height: 10),
                    Text("Selected: $selectedDate"),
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
                    FirebaseDatabase.instance.ref("fridge_items/${item["key"]}").update({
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

    return Scaffold(
      appBar: AppBar(title: const Text("Your Fridge")),
      body: StreamBuilder(
        stream: ref.onValue,
        builder: (context, snapshot) {
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          final data = snapshot.data!.snapshot.value;
          if (data == null) return const Center(child: Text("No items yet"));

          final items = Map<dynamic, dynamic>.from(data as Map);
          final list = items.entries.map((e) {
            final item = Map<String, dynamic>.from(e.value);
            item["key"] = e.key;
            item["daysLeft"] = daysLeft(item["expiration"] ?? "");
            return item;
          }).toList();

          list.sort((a, b) => a["daysLeft"].compareTo(b["daysLeft"]));

          return ListView.builder(
            padding: const EdgeInsets.all(10),
            itemCount: list.length,
            itemBuilder: (context, index) {
              final item = list[index];
              final days = item["daysLeft"];
              
              Color statusColor = Colors.green;
              if (days <= 0) statusColor = Colors.red;
              else if (days <= 3) statusColor = Colors.orange;

              return Card(
                margin: const EdgeInsets.symmetric(vertical: 5),
                child: ListTile(
                  leading: Container(
                    width: 10,
                    decoration: BoxDecoration(
                      color: statusColor,
                      borderRadius: BorderRadius.circular(5),
                    ),
                  ),
                  title: Text(item["name"] ?? "", style: const TextStyle(fontWeight: FontWeight.w500)),
                  subtitle: Text(
                    "${item["fullness"]}\nExp: ${item["expiration"]} ($days days)",
                    style: const TextStyle(fontSize: 12),
                  ),
                  onTap: () => showEditDialog(context, item),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete, size: 20),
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



// *************** Add Item screen *********************
class AddItemScreen extends StatefulWidget {
  const AddItemScreen({super.key});

  @override
  State<AddItemScreen> createState() => _AddItemScreenState();
}

class _AddItemScreenState extends State<AddItemScreen> {
  int step = 0;
  String itemType = ""; // "barcode", "produce", "leftovers"
  String productName = "";
  String fullness = "🌕 Full";
  String expirationDate = "";
  String barcodeScanned = "";
  bool isOCRLoading = false;
  String ocrError = "";
  
  final TextEditingController searchController = TextEditingController();
  final TextEditingController barcodeController = TextEditingController();
  final TextEditingController manualDateController = TextEditingController();
  
  List<String> produceList = [
    "Apple", "Banana", "Orange", "Milk", "Yogurt", "Cheese", 
    "Lettuce", "Tomato", "Chicken", "Beef", "Bread", "Eggs"
  ];

  @override
  void initState() {
    super.initState();
    // Listen for barcode scans from ESP32
    _listenForBarcodes();
  }

  void _listenForBarcodes() {
    // Monitor Firebase for new items added by ESP32
    FirebaseDatabase.instance.ref("fridge_items").onChildAdded.listen((event) {
      final item = Map<String, dynamic>.from(event.snapshot.value as Map);
      
      // If it was just added with "PENDING" expiration, show popup
      if (item["expiration"] == "PENDING" && item["source"] == "scan") {
        // Remove the temporary item
        FirebaseDatabase.instance.ref("fridge_items/${event.snapshot.key}").remove();
        
        // Show popup to set expiration
        _showBarcodeExpirationPopup(item["name"] ?? "Unknown", item["barcode"] ?? "");
      }
    });
  }

  void _showBarcodeExpirationPopup(String productName, String barcode) {
    String scanDate = "";
    bool isScanning = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text("Set Expiration Date"),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      productName,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 20),
                    
                    // OCR Scan Button
                    ElevatedButton.icon(
                      icon: isScanning
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.camera_alt),
                      onPressed: isScanning
                          ? null
                          : () async {
                              setDialogState(() => isScanning = true);
                              await _scanExpirationFromCamera();
                              setDialogState(() {
                                isScanning = false;
                                if (expirationDate.isNotEmpty) {
                                  scanDate = expirationDate;
                                }
                              });
                            },
                      label: Text(isScanning ? "Scanning..." : "📷 Scan Label"),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.blue,
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
                      ),
                    ),
                    
                    const SizedBox(height: 15),
                    
                    // Manual Entry option
                    const Text("Or enter manually:", style: TextStyle(fontSize: 12)),
                    const SizedBox(height: 10),
                    TextField(
                      controller: manualDateController,
                      readOnly: true,
                      decoration: InputDecoration(
                        labelText: "Expiration Date",
                        hintText: "YYYY-MM-DD",
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        prefixIcon: const Icon(Icons.calendar_today),
                      ),
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: DateTime.now(),
                          firstDate: DateTime.now(),
                          lastDate: DateTime(2100),
                        );
                        if (picked != null) {
                          final formattedDate = picked.toIso8601String().split("T")[0];
                          setDialogState(() {
                            scanDate = formattedDate;
                            manualDateController.text = formattedDate;
                          });
                        }
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    // Discard
                    Navigator.pop(context);
                    manualDateController.clear();
                    scanDate = "";
                  },
                  child: const Text("Cancel"),
                ),
                ElevatedButton(
                  onPressed: scanDate.isEmpty ? null : () {
                    // Saving to Firebase
                    FirebaseDatabase.instance.ref("fridge_items").push().set({
                      "name": productName,
                      "fullness": "🌕 Full",
                      "expiration": scanDate,
                      "barcode": barcode,
                      "type": "barcode",
                    });
                    
                    Navigator.pop(context);
                    manualDateController.clear();
                    
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text("✅ Item added!"), duration: Duration(seconds: 1)),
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

  Future<void> _scanExpirationFromCamera() async {
    try {
      final response = await http.post(
        Uri.parse('http://172.20.10.2:5000/ocr'),
        headers: {'Content-Type': 'application/json'},
      ).timeout(const Duration(seconds: 30));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        
        if (data['success']) {
          setState(() {
            expirationDate = data['date'] ?? "";
            manualDateController.text = expirationDate;
          });
        } else {
          ocrError = data['message'] ?? "OCR failed";
        }
      }
    } catch (e) {
      ocrError = "Connection error";
    }
  }

  Future<void> fetchProductFromBarcode(String barcode) async {
    try {
      final response = await http.get(
        Uri.parse('https://world.openfoodfacts.org/api/v0/product/$barcode.json'),
      ).timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        String name = data['product']?['product_name'] ?? "Unknown Product";
        setState(() {
          productName = name;
          barcodeScanned = barcode;
        });
        await Future.delayed(const Duration(milliseconds: 500));
        if (mounted) {
          _scanExpirationFromCamera();
        }
      } else {
        setState(() {
          productName = "Product (Barcode: $barcode)";
          barcodeScanned = barcode;
        });
        await Future.delayed(const Duration(milliseconds: 500));
        if (mounted) {
          _scanExpirationFromCamera();
        }
      }
    } catch (e) {
      setState(() {
        productName = "Product (Barcode: $barcode)";
        barcodeScanned = barcode;
      });
      await Future.delayed(const Duration(milliseconds: 500));
      if (mounted) {
        _scanExpirationFromCamera();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("➕ Add Item")),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: buildStep(),
      ),
    );
  }

  Widget buildStep() {
    switch (step) {
      case 0: return selectTypeStep();
      case 1: return selectItemStep();
      case 2: return selectFullnessStep();
      case 3: return selectExpirationStep();
      case 4: return confirmStep();
      default: return const Text("Error");
    }
  }

  // STEP 0: Select Type
  Widget selectTypeStep() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const Text("How do you want to add an item?", 
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 40),
        
        SizedBox(
          width: double.infinity,
          height: 100,
          child: ElevatedButton(
            onPressed: () {
              setState(() {
                itemType = "barcode";
                step = 1;
              });
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.blue.shade100,
            ),
            child: const Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.barcode_reader, size: 40, color: Colors.blue),
                SizedBox(height: 10),
                Text("Scan Barcode", style: TextStyle(fontSize: 16, color: Colors.blue)),
              ],
            ),
          ),
        ),
        
        const SizedBox(height: 20),
        
        SizedBox(
          width: double.infinity,
          height: 100,
          child: ElevatedButton(
            onPressed: () {
              setState(() {
                itemType = "produce";
                step = 1;
              });
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.green.shade100,
            ),
            child: const Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.local_dining, size: 40, color: Colors.green),
                SizedBox(height: 10),
                Text("Search Produce", style: TextStyle(fontSize: 16, color: Colors.green)),
              ],
            ),
          ),
        ),
        
        const SizedBox(height: 20),
        
        SizedBox(
          width: double.infinity,
          height: 100,
          child: ElevatedButton(
            onPressed: () {
              setState(() {
                itemType = "leftovers";
                step = 1;
              });
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.orange.shade100,
            ),
            child: const Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.restaurant, size: 40, color: Colors.orange),
                SizedBox(height: 10),
                Text("Leftovers", style: TextStyle(fontSize: 16, color: Colors.orange)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // STEP 1: Select Item based on type(Option)
  Widget selectItemStep() {
    if (itemType == "barcode") {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Text("Scan Barcode", style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 20),
          TextField(
            controller: barcodeController,
            autofocus: true,
            decoration: InputDecoration(
              labelText: "Enter or scan barcode",
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              hintText: "e.g., 5901234123457",
            ),
            onSubmitted: (value) {
              if (value.isNotEmpty) {
                fetchProductFromBarcode(value.trim());
                setState(() => step = 3);
              }
            },
          ),
          const SizedBox(height: 20),
          ElevatedButton.icon(
            icon: const Icon(Icons.check),
            label: const Text("Confirm Barcode"),
            onPressed: () {
              if (barcodeController.text.isNotEmpty) {
                fetchProductFromBarcode(barcodeController.text.trim());
                setState(() => step = 3);
              }
            },
          ),
        ],
      );
    } else if (itemType == "produce") {
      List<String> filtered = produceList
          .where((p) => p.toLowerCase().contains(searchController.text.toLowerCase()))
          .toList();

      return Column(
        children: [
          TextField(
            controller: searchController,
            decoration: InputDecoration(
              hintText: "Search vegetables, fruits...",
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              prefixIcon: const Icon(Icons.search),
            ),
            onChanged: (value) {
              setState(() {});
            },
          ),
          const SizedBox(height: 20),
          Expanded(
            child: ListView.builder(
              itemCount: filtered.length,
              itemBuilder: (context, index) {
                return ListTile(
                  leading: const Icon(Icons.local_dining),
                  title: Text(filtered[index]),
                  onTap: () {
                    setState(() {
                      productName = filtered[index];
                      step = 2;
                    });
                  },
                );
              },
            ),
          ),
        ],
      );
    } else {
      // Leftovers
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Text("What are the leftovers?", style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 20),
          TextField(
            onChanged: (value) {
              productName = value;
            },
            decoration: InputDecoration(
              hintText: "e.g., Pizza, Rice, Pasta...",
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
            ),
          ),
          const SizedBox(height: 20),
          ElevatedButton(
            onPressed: productName.isNotEmpty ? () => setState(() => step = 2) : null,
            child: const Text("Next"),
          ),
        ],
      );
    }
  }

  // ***** STEP 2: Selecting Fullness
  Widget selectFullnessStep() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text("$productName", style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 20),
        const Text("How full is this?", style: TextStyle(fontSize: 16)),
        const SizedBox(height: 30),
        Wrap(
          spacing: 15,
          runSpacing: 15,
          children: [
            fullnessBtn("🌕 Full"),
            fullnessBtn("🌔 3/4"),
            fullnessBtn("🌓 1/2"),
            fullnessBtn("🌒 1/4"),
            fullnessBtn("🌑 Empty"),
          ],
        ),
      ],
    );
  }

  Widget fullnessBtn(String v) => ElevatedButton(
    onPressed: () {
      setState(() {
        fullness = v;
        step = 3;
      });
    },
    style: ElevatedButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
    ),
    child: Text(v, style: const TextStyle(fontSize: 16)),
  );

  // STEP 3: Select Expiration
  Widget selectExpirationStep() {
    return SingleChildScrollView(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text("$productName", style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 20),
          const Text("When does it expire?", style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 20),
          
          // OCR Scanner Button
          if (itemType == "barcode" || itemType == "leftovers")
            ElevatedButton.icon(
              icon: isOCRLoading
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.camera_alt),
              onPressed: isOCRLoading ? null : () async {
                setState(() {
                  isOCRLoading = true;
                  ocrError = "";
                });
                await _scanExpirationFromCamera();
                setState(() => isOCRLoading = false);
              },
              label: Text(isOCRLoading ? "Scanning..." : "📷 Scan Date from Label"),
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
                backgroundColor: Colors.blue,
              ),
            ),
          
          if (itemType == "barcode" || itemType == "leftovers")
            const SizedBox(height: 15),
          
          // Error Message
          if (ocrError.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.orange.shade100,
                border: Border.all(color: Colors.orange),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(ocrError, style: TextStyle(color: Colors.orange.shade900)),
            ),
          
          const SizedBox(height: 20),
          const Divider(),
          const SizedBox(height: 20),
          
          // Manual Date Entry
          const Text("Or enter date manually:", style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
          const SizedBox(height: 15),
          TextField(
            controller: manualDateController,
            readOnly: true,
            decoration: InputDecoration(
              labelText: "Expiration Date",
              hintText: "YYYY-MM-DD",
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              prefixIcon: const Icon(Icons.calendar_today),
            ),
            onTap: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: DateTime.now(),
                firstDate: DateTime.now(),
                lastDate: DateTime(2100),
              );
              if (picked != null) {
                final formattedDate = picked.toIso8601String().split("T")[0];
                setState(() {
                  expirationDate = formattedDate;
                  manualDateController.text = formattedDate;
                });
              }
            },
          ),
          
          const SizedBox(height: 30),
          ElevatedButton(
            onPressed: expirationDate.isEmpty ? null : () => setState(() => step = 4),
            child: const Text("Next"),
          ),
        ],
      ),
    );
  }

  // ***** STEP 4: Confirm *******
  Widget confirmStep() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text("Item: ", style: TextStyle(fontWeight: FontWeight.bold)),
                    Expanded(child: Text(productName)),
                  ],
                ),
                const SizedBox(height: 10),
                if (itemType != "barcode")
                  Row(
                    children: [
                      const Text("Fullness: ", style: TextStyle(fontWeight: FontWeight.bold)),
                      Text(fullness),
                    ],
                  ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    const Text("Expires: ", style: TextStyle(fontWeight: FontWeight.bold)),
                    Text(expirationDate),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 40),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            ElevatedButton(
              onPressed: () => setState(() => step = 0),
              child: const Text("Cancel"),
            ),
            ElevatedButton(
              onPressed: () async {
                await FirebaseDatabase.instance.ref("fridge_items").push().set({
                  "name": productName,
                  "fullness": fullness,
                  "expiration": expirationDate,
                  "type": itemType,
                  "barcode": barcodeScanned,
                });
                
                setState(() {
                  step = 0;
                  itemType = "";
                  productName = "";
                  fullness = "🌕 Full";
                  expirationDate = "";
                  barcodeScanned = "";
                  ocrError = "";
                  barcodeController.clear();
                  searchController.clear();
                  manualDateController.clear();
                });
                
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text("✅ Item added!"), duration: Duration(seconds: 2)),
                );
              },
              child: const Text("Save Item"),
            ),
          ],
        ),
      ],
    );
  }
}



// *************** Shopping List *********************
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
      appBar: AppBar(title: const Text("🛒 Shopping List")),
      body: StreamBuilder(
        stream: fridgeRef.onValue,
        builder: (context, fridgeSnapshot) {
          if (!fridgeSnapshot.hasData) return const Center(child: CircularProgressIndicator());
          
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
              
              if (cartSnapshot.hasData && cartSnapshot.data!.snapshot.value != null) {
                final cartData = Map<dynamic, dynamic>.from(cartSnapshot.data!.snapshot.value as Map);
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
                bool isLowFullness = item["fullness"] == "🌒 1/4" || item["fullness"] == "🌓 1/2" || item["fullness"] == "🌑 Empty";
                bool isExpiringSoon = item["daysLeft"] <= 3 && item["daysLeft"] > 0;
                bool isExpired = item["daysLeft"] <= 0;
                bool notInCart = !cartItemNames.contains(item["name"]);
                
                return (isLowFullness || isExpiringSoon || isExpired) && notInCart;
              }).toList();

              recommended.sort((a, b) => a["daysLeft"].compareTo(b["daysLeft"]));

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
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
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
                                  .where((item) => item["name"].toLowerCase().contains(query.toLowerCase()))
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

                        // Add to list Button
                        ElevatedButton(
                          onPressed: () => _addToCart(searchController.text, cartRef),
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
                          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              "Suggested Items / Expiring Soon ⏳(${recommended.length})",
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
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
                                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
                                          textAlign: TextAlign.center,
                                          maxLines: 3,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      if (item["daysLeft"] <= 0)
                                        const Text("Expired", style: TextStyle(fontSize: 10, color: Colors.red, fontWeight: FontWeight.bold))
                                      else if (item["daysLeft"] <= 2)
                                        Text(
                                          "${item["daysLeft"]} days",
                                          style: const TextStyle(fontSize: 10, color: Colors.orange, fontWeight: FontWeight.bold),
                                        )
                                      else
                                        Text(
                                          "${item["daysLeft"]} days",
                                          style: const TextStyle(fontSize: 10, color: Colors.amber),
                                        ),
                                      const SizedBox(height: 6),
                                      SizedBox(
                                        width: double.infinity,
                                        height: 32,
                                        child: ElevatedButton(
                                          onPressed: () => _addToCart(item["name"], cartRef),
                                          style: ElevatedButton.styleFrom(
                                            padding: EdgeInsets.zero,
                                          ),
                                          child: const Text("Add", style: TextStyle(fontSize: 11)),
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
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                      ),
                    ),
                  ),

                  Expanded(
                    child: cartItems.isEmpty
                        ? const Center(
                            child: Text("Cart is empty"),
                          )
                        : ListView(
                            padding: const EdgeInsets.symmetric(horizontal: 15),
                            children: cartItems.map((item) {
                              return Card(
                                margin: const EdgeInsets.symmetric(vertical: 5),
                                child: ListTile(
                                  leading: const Text("→", style: TextStyle(fontSize: 16, color: Colors.grey)),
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



// ***************** Calendar *******************
class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key});

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  bool yearView = false;
  DateTime selectedDay = DateTime.now();
  DateTime focusedDay = DateTime.now();
  int viewYear = DateTime.now().year;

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
        actions: [
          IconButton(
            icon: Icon(yearView ? Icons.calendar_today : Icons.calendar_view_month),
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

          // *********** YEAR VIEW (With item "dots")
          if (yearView) {
            return Column(
              children: [
                // Year Navigation
                Padding(
                  padding: const EdgeInsets.all(15),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_left, size: 28),
                        onPressed: () {
                          setState(() => viewYear--);
                        },
                      ),
                      Text(
                        viewYear.toString(),
                        style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                      ),
                      IconButton(
                        icon: const Icon(Icons.arrow_right, size: 28),
                        onPressed: () {
                          setState(() => viewYear++);
                        },
                      ),
                    ],
                  ),
                ),
                const Divider(),

                // 12 months grid
                Expanded(
                  child: GridView.builder(
                    padding: const EdgeInsets.all(10),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3, // 3 months per row
                      childAspectRatio: 1,
                    ),
                    itemCount: 12,
                    itemBuilder: (context, monthIndex) {
                      final month = monthIndex + 1;
                      final monthName = [
                        'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
                        'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
                      ][monthIndex];

                      // Get days in this month that have events
                      final daysWithEvents = <int, List<Map>>{};
                      events.forEach((date, items) {
                        if (date.year == viewYear && date.month == month) {
                          daysWithEvents[date.day] = items;
                        }
                      });

                      // Get number of days in month
                      final daysInMonth = DateTime(viewYear, month + 1, 0).day;

                      return GestureDetector(
                        onTap: () {
                          setState(() {
                            yearView = false;
                            focusedDay = DateTime(viewYear, month, 1);
                          });
                        },
                        child: Card(
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                // Month name
                                Text(
                                  monthName,
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                ),
                                const SizedBox(height: 8),

                                // Days grid (7 columns for week)
                                Expanded(
                                  child: GridView.builder(
                                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: 7,
                                    ),
                                    itemCount: daysInMonth,
                                    physics: const NeverScrollableScrollPhysics(),
                                    itemBuilder: (context, dayIndex) {
                                      final day = dayIndex + 1;
                                      final hasEvent = daysWithEvents.containsKey(day);
                                      final eventItems = daysWithEvents[day] ?? [];

                                      // Check if expired or expiring soon
                                      Color dotColor = Colors.transparent;
                                      if (hasEvent) {
                                        final now = DateTime.now();
                                        final expDate = DateTime(viewYear, month, day);
                                        final daysLeft = expDate.difference(now).inDays;

                                        if (daysLeft <= 0) {
                                          dotColor = Colors.red; // Expired
                                        } else if (daysLeft <= 2) {
                                          dotColor = Colors.orange; // Expiring soon
                                        } else {
                                          dotColor = Colors.green; // Safe
                                        }
                                      }

                                      return Center(
                                        child: Column(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            Text(
                                              day.toString(),
                                              style: const TextStyle(fontSize: 10),
                                            ),
                                            if (hasEvent)
                                              Container(
                                                width: 6,
                                                height: 6,
                                                decoration: BoxDecoration(
                                                  color: dotColor,
                                                  shape: BoxShape.circle,
                                                ),
                                              ),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),

                // Legend
                Padding(
                  padding: const EdgeInsets.all(15),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      Row(
                        children: [
                          Container(width: 12, height: 12, decoration: BoxDecoration(color: Colors.green, shape: BoxShape.circle)),
                          const SizedBox(width: 8),
                          const Text("Safe", style: TextStyle(fontSize: 12)),
                        ],
                      ),
                      Row(
                        children: [
                          Container(width: 12, height: 12, decoration: BoxDecoration(color: Colors.orange, shape: BoxShape.circle)),
                          const SizedBox(width: 8),
                          const Text("Soon", style: TextStyle(fontSize: 12)),
                        ],
                      ),
                      Row(
                        children: [
                          Container(width: 12, height: 12, decoration: BoxDecoration(color: Colors.red, shape: BoxShape.circle)),
                          const SizedBox(width: 8),
                          const Text("Expired", style: TextStyle(fontSize: 12)),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            );
          }

          // ********* Normal Month View *************
          final selectedEvents = events[DateTime(selectedDay.year, selectedDay.month, selectedDay.day)] ?? [];
          
          // Get only upcoming events (future dates)
          final now = DateTime.now();
          final upcoming = events.entries
              .where((e) => e.key.isAfter(DateTime(now.year, now.month, now.day)))
              .toList()
            ..sort((a, b) => a.key.compareTo(b.key));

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
                eventLoader: (day) => events[DateTime(day.year, day.month, day.day)] ?? [],
                calendarFormat: CalendarFormat.month,
                availableCalendarFormats: const{CalendarFormat.month: 'Month'},
              ),
              const SizedBox(height: 15),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 15),
                  children: [
                    const Text("Selected day:", style: TextStyle(fontWeight: FontWeight.bold)),
                    ...selectedEvents.map((item) => ListTile(
                          title: Text(item["name"]),
                          subtitle: Text("${item["fullness"]} | Exp: ${item["expiration"]}"),
                        )),
                    const SizedBox(height: 20),
                    const Text("Upcoming Expirations:", style: TextStyle(fontWeight: FontWeight.bold)),
                    ...upcoming.take(10).expand((entry) {
                      return entry.value.map((item) => ListTile(
                            title: Text(item["name"]),
                            subtitle: Text("${item["fullness"]} | Expires: ${entry.key.toString().split(' ')[0]}"),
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








































