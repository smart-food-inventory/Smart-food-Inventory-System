import 'package:flutter/material.dart';

import '../screens/link_fridge_screen.dart';

/// Top-bar button that opens the Link-Fridge-Screen, where the fridge's QR
/// code is scanned once so the door screen shows this account's items.
class LinkFridgeButton extends StatelessWidget {
  const LinkFridgeButton({super.key});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      key: const Key('link_fridge_button'),
      tooltip: 'Link fridge',
      icon: const Icon(Icons.qr_code_2),
      onPressed: () => Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => const LinkFridgeScreen())),
    );
  }
}
