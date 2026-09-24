import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';

import '../widgets/sign_out_button.dart';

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
      appBar: AppBar(
        title: const Text("Your Fridge"),
        actions: const [SignOutButton()],
      ),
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
