import 'dart:convert';

import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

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
