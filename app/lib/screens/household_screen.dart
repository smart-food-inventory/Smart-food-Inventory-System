import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/household_service.dart';
import '../theme/freshtrack.dart';
import '../utils/invite_code.dart';

typedef CreateInvite = Future<String> Function();
typedef JoinHousehold = Future<void> Function(String code);
typedef LeaveHousehold = Future<void> Function();
typedef RemoveMember = Future<void> Function(String uid);

/// Household-Screen (#5, #20): see who shares the fridge, invite someone
/// with a code, join another household, or leave.
///
/// Every database call can be swapped out so the screen is widget-testable.
class HouseholdScreen extends StatefulWidget {
  const HouseholdScreen({
    super.key,
    required this.myUid,
    required this.householdId,
    this.members,
    this.createInvite,
    this.join,
    this.leave,
    this.removeMember,
  });

  final String myUid;
  final String householdId;
  final Stream<List<HouseholdMember>>? members;
  final CreateInvite? createInvite;
  final JoinHousehold? join;
  final LeaveHousehold? leave;
  final RemoveMember? removeMember;

  @override
  State<HouseholdScreen> createState() => _HouseholdScreenState();
}

class _HouseholdScreenState extends State<HouseholdScreen> {
  late final HouseholdService? _service = _needsService
      ? HouseholdService()
      : null;
  late final Stream<List<HouseholdMember>> _members =
      widget.members ?? _service!.watchMembers();
  final _codeField = TextEditingController();

  String? _invite;
  String? _error;
  String? _message;
  bool _busy = false;

  bool get _needsService =>
      widget.members == null ||
      widget.createInvite == null ||
      widget.join == null ||
      widget.leave == null ||
      widget.removeMember == null;

  bool get _isOwner => widget.householdId == widget.myUid;

  @override
  void dispose() {
    _codeField.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      await action();
    } on HouseholdException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) {
        setState(
          () => _error =
              'Something went wrong. Check your connection and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _makeInvite() => _run(() async {
    final code = await (widget.createInvite ?? _service!.createInvite)();
    if (mounted) setState(() => _invite = code);
  });

  Future<void> _join() async {
    final raw = _codeField.text;
    if (normalizeInviteCode(raw) == null) {
      setState(() {
        _message = null;
        _error = kInviteInvalid;
      });
      return;
    }
    await _run(() async {
      await (widget.join ?? (c) => _service!.join(c))(raw);
      if (!mounted) return;
      _codeField.clear();
      setState(
        () =>
            _message = 'You joined the household. Its fridge is now yours too.',
      );
      Navigator.of(context).maybePop();
    });
  }

  Future<void> _leave() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Leave this household?'),
        content: const Text(
          'The items stay with the household. You go back to your own, '
          'empty fridge and can join again with a new code.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('household_leave_confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Leave'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _run(() async {
      await (widget.leave ?? _service!.leave)();
      if (mounted) Navigator.of(context).maybePop();
    });
  }

  Future<void> _remove(HouseholdMember m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${m.name}?'),
        content: const Text('They will no longer see or change this fridge.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('household_remove_confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _run(() => (widget.removeMember ?? _service!.removeMember)(m.uid));
  }

  Future<void> _copyInvite() async {
    final code = _invite;
    if (code == null) return;
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Code copied')));
  }

  static const _maxContentWidth = 560.0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Ft.scaffold,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            // Phone-width column on tablets and the web, like Add Item.
            final side = box.maxWidth > _maxContentWidth + 32
                ? (box.maxWidth - _maxContentWidth) / 2
                : 16.0;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(side, 8, side, 8),
                  child: const _Header(
                    eyebrow: 'SHARED FRIDGE',
                    title: 'Household',
                  ),
                ),
                // Thin bar under the header while something is saving, so
                // it shows no matter where the list is scrolled.
                SizedBox(
                  height: 3,
                  child: _busy
                      ? const LinearProgressIndicator(
                          key: Key('household_busy'),
                          semanticsLabel: 'Working',
                          color: Ft.green,
                          backgroundColor: Ft.greenSoft,
                        )
                      : null,
                ),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(side, 8, side, 24),
                    children: _buildSections(),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  List<Widget> _buildSections() {
    return [
      const Text(
        'Everyone in your household sees and updates the same fridge '
        'and shopping list on their own phone.',
        style: _body,
      ),
      const SizedBox(height: 14),
      _SectionCard(
        title: 'People',
        icon: Icons.group_outlined,
        child: StreamBuilder<List<HouseholdMember>>(
          stream: _members,
          builder: (context, snap) => _buildPeople(snap),
        ),
      ),
      const SizedBox(height: 12),
      _SectionCard(
        title: 'Invite someone',
        icon: Icons.person_add_alt_1_outlined,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Give them this code. They enter it under Household > '
              'Join a household. It works for 24 hours.',
              style: _body,
            ),
            const SizedBox(height: 14),
            if (_invite != null) ...[
              _InviteCodePanel(code: _invite!, onCopy: _copyInvite),
              const SizedBox(height: 12),
            ],
            _primaryButton(
              key: const Key('household_make_invite'),
              onPressed: _busy ? null : _makeInvite,
              icon: _invite == null ? Icons.key_outlined : Icons.refresh,
              label: _invite == null ? 'Get an invite code' : 'Get a new code',
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      if (_isOwner) _buildJoinCard() else _buildLeaveCard(),
      if (_error != null) ...[
        const SizedBox(height: 12),
        _Notice(
          text: _error!,
          textKey: const Key('household_error'),
          icon: Icons.error_outline,
          color: Ft.danger,
          background: Ft.dangerSoft,
        ),
      ],
      if (_message != null) ...[
        const SizedBox(height: 12),
        _Notice(
          text: _message!,
          textKey: const Key('household_message'),
          icon: Icons.check_circle_outline,
          color: Ft.greenDark,
          background: Ft.greenSoft,
        ),
      ],
    ];
  }

  Widget _buildPeople(AsyncSnapshot<List<HouseholdMember>> snap) {
    if (snap.hasError) {
      return const _Notice(
        text:
            'Could not load the people in this household. Check your '
            'connection and try again.',
        textKey: Key('household_members_error'),
        icon: Icons.cloud_off_outlined,
        color: Ft.danger,
        background: Ft.dangerSoft,
      );
    }
    final people = snap.data;
    if (people == null) {
      return const Padding(
        key: Key('household_members_loading'),
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: Ft.green,
              semanticsLabel: 'Loading people',
            ),
          ),
        ),
      );
    }
    if (people.isEmpty) {
      return const Padding(
        key: Key('household_members_empty'),
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text(
          'No one has joined yet. Send someone an invite code below.',
          style: _body,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < people.length; i++) ...[
          if (i > 0) const Divider(height: 1, color: Ft.borderSoft),
          _MemberRow(
            key: Key('household_member_${people[i].uid}'),
            member: people[i],
            isMe: people[i].uid == widget.myUid,
            showRemove: _isOwner && !people[i].isOwner,
            onRemove: _busy ? null : () => _remove(people[i]),
          ),
        ],
      ],
    );
  }

  Widget _buildJoinCard() {
    return _SectionCard(
      title: 'Join a household',
      icon: Icons.login_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Got a code from someone? Enter it to share their '
            'fridge. Anything in your fridge now moves over with you.',
            style: _body,
          ),
          const SizedBox(height: 14),
          const ExcludeSemantics(child: Text('Invite code', style: Ft.label)),
          const SizedBox(height: 6),
          Semantics(
            label: 'Invite code',
            child: TextField(
              key: const Key('household_code_field'),
              controller: _codeField,
              textCapitalization: TextCapitalization.characters,
              autocorrect: false,
              enableSuggestions: false,
              maxLength: 7,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                letterSpacing: 2,
                color: Ft.ink,
              ),
              decoration: Ft.input(
                hint: 'K7R M2Q',
                icon: Icons.vpn_key_outlined,
              ).copyWith(counterText: ''),
              onSubmitted: (_) => _join(),
            ),
          ),
          const SizedBox(height: 12),
          _primaryButton(
            key: const Key('household_join'),
            onPressed: _busy ? null : _join,
            icon: Icons.group_add_outlined,
            label: 'Join',
          ),
        ],
      ),
    );
  }

  Widget _buildLeaveCard() {
    return _SectionCard(
      title: 'Leave household',
      icon: Icons.logout,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'The items stay with the household. You go back to your own, '
            'empty fridge and can join again with a new code.',
            style: _body,
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 52,
            child: OutlinedButton.icon(
              key: const Key('household_leave'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Ft.danger,
                backgroundColor: Ft.card,
                side: const BorderSide(color: Ft.dangerSoft, width: 1.5),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(Ft.radiusSmall),
                ),
                textStyle: const TextStyle(
                  fontFamily: Ft.fontFamily,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              onPressed: _busy ? null : _leave,
              icon: const Icon(Icons.logout, size: 20),
              label: const Text('Leave this household'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _primaryButton({
    required Key key,
    required VoidCallback? onPressed,
    required IconData icon,
    required String label,
  }) {
    return SizedBox(
      height: 52,
      child: ElevatedButton.icon(
        key: key,
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: Ft.green,
          foregroundColor: Colors.white,
          disabledBackgroundColor: Ft.green.withValues(alpha: 0.55),
          disabledForegroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Ft.radiusSmall),
          ),
          textStyle: const TextStyle(
            fontFamily: Ft.fontFamily,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        icon: Icon(icon, size: 20),
        label: Text(label),
      ),
    );
  }
}

const _body = TextStyle(fontSize: 14, height: 1.4, color: Ft.inkSoft);

/// Back arrow, eyebrow and title, the same header as the Add Item screen.
class _Header extends StatelessWidget {
  const _Header({required this.eyebrow, required this.title});

  final String eyebrow;
  final String title;

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();
    return Row(
      children: [
        if (canPop) ...[
          IconButton(
            key: const Key('household_back'),
            tooltip: 'Back',
            style: IconButton.styleFrom(
              backgroundColor: Ft.card,
              foregroundColor: Ft.ink,
              minimumSize: const Size(48, 48),
              side: const BorderSide(color: Ft.borderSoft),
            ),
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back_rounded, size: 20),
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(eyebrow, style: Ft.eyebrow),
              const SizedBox(height: 2),
              Semantics(
                header: true,
                child: Text(title, style: Ft.heading),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// White rounded card with a small icon and a heading.
class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.icon,
    required this.child,
  });

  final String title;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Ft.card,
        borderRadius: BorderRadius.circular(Ft.radius),
        border: Border.all(color: Ft.borderSoft),
        boxShadow: Ft.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: Ft.greenSoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Icon(icon, size: 18, color: Ft.greenDark),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(title, style: Ft.sectionTitle),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

/// One person in the People card: initial, name, and a remove button for
/// the household's creator.
class _MemberRow extends StatelessWidget {
  const _MemberRow({
    super.key,
    required this.member,
    required this.isMe,
    required this.showRemove,
    required this.onRemove,
  });

  final HouseholdMember member;
  final bool isMe;
  final bool showRemove;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final name = member.name.trim();
    final initial = name.isEmpty
        ? '?'
        : String.fromCharCode(name.runes.first).toUpperCase();
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: Row(
        children: [
          ExcludeSemantics(
            child: Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: member.isOwner ? Ft.greenSoft : Ft.blueSoft,
              ),
              child: Text(
                initial,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: member.isOwner ? Ft.greenDark : Ft.inkSoft,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isMe ? '${member.name} (you)' : member.name,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: Ft.ink,
                    ),
                  ),
                  if (member.isOwner) ...[
                    const SizedBox(height: 2),
                    const Text(
                      'Started this household',
                      style: TextStyle(fontSize: 12.5, color: Ft.muted),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (showRemove)
            IconButton(
              key: Key('household_remove_${member.uid}'),
              tooltip: 'Remove ${member.name}',
              style: IconButton.styleFrom(
                foregroundColor: Ft.danger,
                minimumSize: const Size(48, 48),
              ),
              icon: const Icon(Icons.person_remove_outlined, size: 22),
              onPressed: onRemove,
            ),
        ],
      ),
    );
  }
}

/// The invite code, big and easy to read out, on the dark green panel used
/// by the Fridge summary.
class _InviteCodePanel extends StatelessWidget {
  const _InviteCodePanel({required this.code, required this.onCopy});

  final String code;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('household_invite_panel'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      decoration: BoxDecoration(
        color: Ft.forest,
        borderRadius: BorderRadius.circular(Ft.radius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'INVITE CODE',
            textAlign: TextAlign.center,
            style: Ft.eyebrow.copyWith(color: Ft.mint),
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, box) {
              // Smaller on 320 px phones so "K7R M2Q" stays on one line.
              final size = box.maxWidth < 240 ? 26.0 : 36.0;
              return Semantics(
                label: 'Invite code ${code.split('').join(' ')}',
                excludeSemantics: true,
                child: SelectableText(
                  formatInviteCode(code),
                  key: const Key('household_invite_code'),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: size,
                    height: 1.2,
                    fontWeight: FontWeight.w800,
                    letterSpacing: size / 8,
                    color: Colors.white,
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 4),
          const Text(
            'Works for 24 hours',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: Color(0xCCFFFFFF),
            ),
          ),
          const SizedBox(height: 12),
          Center(
            child: FilledButton.icon(
              key: const Key('household_copy_code'),
              onPressed: onCopy,
              style: FilledButton.styleFrom(
                backgroundColor: Ft.mint,
                foregroundColor: Ft.forest,
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(horizontal: 20),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999),
                ),
                textStyle: const TextStyle(
                  fontFamily: Ft.fontFamily,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              icon: const Icon(Icons.copy_rounded, size: 18),
              label: const Text('Copy code'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Tinted message box with an icon, for errors and confirmations.
class _Notice extends StatelessWidget {
  const _Notice({
    required this.text,
    required this.textKey,
    required this.icon,
    required this.color,
    required this.background,
  });

  final String text;
  final Key textKey;
  final IconData icon;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(Ft.radiusSmall),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                key: textKey,
                style: TextStyle(
                  color: color,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
