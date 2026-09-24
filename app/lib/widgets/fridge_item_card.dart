import 'package:flutter/material.dart';
import '../models/fridge_item.dart';

class FridgeItemCard extends StatelessWidget {
    const FridgeItemCard({
        super.key,
        required this.item,
        required this.daysLeft,
        this.onTap,
        this.onDelete.
    });

    final FridgeItem item;
    final int daysLeft;
    final VoidCallBack? onTap;
    final VoidCallBack? onDelete;

    Color get _statusColor {
        if (daysLeft <= 0) return Colors.red;
        if (daysLeft <= 3) return Colors.orange;
        return Colors.green;
    }

    @override
    Widget build(BuildContext context) {
        return Card(
            margin: const EdgeInsets.symmetric(vertical: 5),
            child: ListTile(
                leading: Container(
                    width: 10,
                    decoration: BoxDecoration(
                        color: _statusColor,
                        borderRadius: BorderRadius.circular(5),
                    ),
                ),
                title: Text(item.name, style: const TextStyle(fontWeight: FontWeight.w500)),
                subtitle: Text(
                    "${item.fullness}\nExp: ${item.expiration} ($daysLeft days)",
                    style: const TextStyle(fontSize: 12),
                ),
                onTap: onTap,
                trailing: IconButton(
                    icon: const Icon(Icons.delete, size: 20),
                    onPressed: onDelete,
                ),
            ),
        );
    }
}