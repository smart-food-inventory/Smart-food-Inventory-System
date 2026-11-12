import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../screens/household_screen.dart';
import '../screens/link_fridge_screen.dart';
import '../services/auth_service.dart';
import '../services/user_db.dart';
import '../utils/reminders.dart';
import 'expiry_reminders.dart';
import '../theme/freshtrack.dart';
import 'freshtrack_chrome.dart';

enum _AccountAction { household, reminders, linkFridge, signOut }

/// The avatar in the top bar. Tapping it opens the account menu, where the
/// fridge screen is linked and the user signs out.
class AccountMenuButton extends StatelessWidget {
  const AccountMenuButton({super.key});

  Future<void> _open(BuildContext context) async {
    final choice = await showModalBottomSheet<_AccountAction>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const Key('account_menu_household'),
              leading: const Icon(Icons.group_outlined, color: Ft.green),
              title: const Text('Household'),
              subtitle: const Text(
                'Share this fridge with the people you live with',
              ),
              onTap: () => Navigator.pop(context, _AccountAction.household),
            ),
            ListTile(
              key: const Key('account_menu_reminders'),
              leading: const Icon(
                Icons.notifications_outlined,
                color: Ft.green,
              ),
              title: const Text('Expiry reminders'),
              subtitle: const Text(
                'A note at 9 am about food that expires soon',
              ),
              onTap: () => Navigator.pop(context, _AccountAction.reminders),
            ),
            ListTile(
              key: const Key('account_menu_link_fridge'),
              leading: const Icon(Icons.qr_code_2, color: Ft.green),
              title: const Text('Link fridge screen'),
              subtitle: const Text('Scan the QR code shown on the fridge'),
              onTap: () => Navigator.pop(context, _AccountAction.linkFridge),
            ),
            ListTile(
              key: const Key('account_menu_sign_out'),
              leading: const Icon(Icons.logout),
              title: const Text('Sign out'),
              onTap: () => Navigator.pop(context, _AccountAction.signOut),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !context.mounted) return;
    if (choice == _AccountAction.household) {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => HouseholdScreen(
            myUid: uid,
            householdId: currentHouseholdId ?? uid,
          ),
        ),
      );
    } else if (choice == _AccountAction.reminders) {
      await _pickReminderDays(context);
    } else if (choice == _AccountAction.linkFridge) {
      await Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const LinkFridgeScreen()));
    } else {
      await _confirmAndSignOut(context);
    }
  }

  Future<void> _pickReminderDays(BuildContext context) async {
    final ref = userRef('settings/reminderDays');
    final current = readReminderDays((await ref.get()).value);
    if (!context.mounted) return;
    final picked = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Remind me'),
        children: [
          for (final d in kReminderDayChoices)
            SimpleDialogOption(
              key: Key('reminder_days_$d'),
              onPressed: () => Navigator.pop(context, d),
              child: Row(
                children: [
                  Icon(
                    d == current
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    color: Ft.green,
                  ),
                  const SizedBox(width: 12),
                  Text(reminderChoiceLabel(d)),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked == null || picked == current) return;
    await ref.set(picked);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            picked == 0
                ? 'Expiry reminders are off'
                : 'You will be reminded ${reminderChoiceLabel(picked).toLowerCase()} food expires',
          ),
        ),
      );
    }
  }

  Future<void> _confirmAndSignOut(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sign out?'),
        content: const Text('You can sign back in any time.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('account_menu_sign_out_confirm'),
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
    return Tooltip(
      message: 'Account',
      child: InkWell(
        key: const Key('account_menu_button'),
        customBorder: const CircleBorder(),
        onTap: () => _open(context),
        child: const FreshTrackAvatar(),
      ),
    );
  }
}
