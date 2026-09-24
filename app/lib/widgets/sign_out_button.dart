import 'package:flutter/material.dart';

import '../services/auth_service.dart';

/// App bar button that signs the current user out. The auth gate then
/// shows the welcome screen again.
class SignOutButton extends StatelessWidget {
  const SignOutButton({super.key});

  Future<void> _confirmAndSignOut(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sign out?'),
        content: const Text('You can sign back in any time.'),
        actions: [
          TextButton(
            key: const Key('sign_out_cancel'),
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('sign_out_confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await AuthService().signOut();
    }
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      key: const Key('sign_out_button'),
      tooltip: 'Sign out',
      icon: const Icon(Icons.logout),
      onPressed: () => _confirmAndSignOut(context),
    );
  }
}
