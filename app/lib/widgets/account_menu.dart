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
      isScrollControlled: true,
      backgroundColor: Ft.scaffold,
      // Phone-width sheet on tablets and the web.
      constraints: const BoxConstraints(maxWidth: 560),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => const _AccountSheet(),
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
        backgroundColor: Ft.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Ft.radius),
        ),
        title: const Text('Remind me', style: Ft.heading),
        children: [
          for (final d in kReminderDayChoices)
            SimpleDialogOption(
              key: Key('reminder_days_$d'),
              onPressed: () => Navigator.pop(context, d),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              child: Row(
                children: [
                  Icon(
                    d == current
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    color: Ft.green,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      reminderChoiceLabel(d),
                      style: const TextStyle(fontSize: 15, color: Ft.ink),
                    ),
                  ),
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
        backgroundColor: Ft.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Ft.radius),
        ),
        title: const Text('Sign out?', style: Ft.heading),
        content: const Text('You can sign back in any time.'),
        actions: [
          TextButton(
            key: const Key('account_menu_sign_out_cancel'),
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('account_menu_sign_out_confirm'),
            style: TextButton.styleFrom(foregroundColor: Ft.danger),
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
      child: Semantics(
        button: true,
        child: InkWell(
          key: const Key('account_menu_button'),
          customBorder: const CircleBorder(),
          onTap: () => _open(context),
          // 48 px tap target around the 36 px avatar.
          child: const SizedBox(
            width: 48,
            height: 48,
            child: Center(child: FreshTrackAvatar()),
          ),
        ),
      ),
    );
  }
}

/// The sheet the avatar opens: a small header, the account options in one
/// rounded card, and Sign out in its own card underneath.
class _AccountSheet extends StatelessWidget {
  const _AccountSheet();

  @override
  Widget build(BuildContext context) {
    void pick(_AccountAction action) => Navigator.pop(context, action);

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const ExcludeSemantics(child: FreshTrackAvatar(size: 44)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('SETTINGS', style: Ft.eyebrow),
                      const SizedBox(height: 2),
                      Semantics(
                        header: true,
                        child: const Text('Account', style: Ft.heading),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _MenuGroup(
              children: [
                _MenuRow(
                  rowKey: const Key('account_menu_household'),
                  icon: Icons.group_outlined,
                  title: 'Household',
                  subtitle: 'Share this fridge with the people you live with',
                  onTap: () => pick(_AccountAction.household),
                ),
                _MenuRow(
                  rowKey: const Key('account_menu_reminders'),
                  icon: Icons.notifications_outlined,
                  title: 'Expiry reminders',
                  subtitle: 'A note at 9 am about food that expires soon',
                  onTap: () => pick(_AccountAction.reminders),
                ),
                _MenuRow(
                  rowKey: const Key('account_menu_link_fridge'),
                  icon: Icons.qr_code_2,
                  title: 'Link fridge screen',
                  subtitle: 'Scan the QR code shown on the fridge',
                  onTap: () => pick(_AccountAction.linkFridge),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _MenuGroup(
              children: [
                _MenuRow(
                  rowKey: const Key('account_menu_sign_out'),
                  icon: Icons.logout,
                  title: 'Sign out',
                  danger: true,
                  onTap: () => pick(_AccountAction.signOut),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// White rounded card holding menu rows, with hairlines between them.
class _MenuGroup extends StatelessWidget {
  const _MenuGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Ft.card,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Ft.radius),
        side: const BorderSide(color: Ft.borderSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              const Divider(
                height: 1,
                indent: 64,
                color: Ft.borderSoft,
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({
    required this.rowKey,
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.danger = false,
  });

  final Key rowKey;
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  /// Red text and icon, for Sign out.
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final color = danger ? Ft.danger : Ft.greenDark;
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          key: rowKey,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: danger ? Ft.dangerSoft : Ft.greenSoft,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(icon, size: 20, color: color),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: danger ? Ft.danger : Ft.ink,
                          ),
                        ),
                        if (subtitle != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            subtitle!,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: Ft.muted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (!danger)
                    const Icon(
                      Icons.chevron_right_rounded,
                      size: 22,
                      color: Ft.mutedLight,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
