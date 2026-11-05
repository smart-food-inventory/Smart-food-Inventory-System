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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Ft.scaffold,
      appBar: AppBar(title: const Text('Household')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'Everyone in your household sees and updates the same fridge '
              'and shopping list on their own phone.',
              style: TextStyle(fontSize: 16, color: Ft.inkSoft),
            ),
            const SizedBox(height: 20),
            _card(
              title: 'People',
              child: StreamBuilder<List<HouseholdMember>>(
                stream: _members,
                builder: (context, snap) {
                  final people = snap.data;
                  if (people == null) {
                    return const Padding(
                      padding: EdgeInsets.all(12),
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                  return Column(
                    children: [
                      for (final m in people)
                        ListTile(
                          key: Key('household_member_${m.uid}'),
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.person, color: Ft.green),
                          title: Text(
                            m.uid == widget.myUid ? '${m.name} (you)' : m.name,
                          ),
                          subtitle: m.isOwner
                              ? const Text('Started this household')
                              : null,
                          trailing: _isOwner && !m.isOwner
                              ? IconButton(
                                  key: Key('household_remove_${m.uid}'),
                                  tooltip: 'Remove ${m.name}',
                                  icon: const Icon(
                                    Icons.person_remove_outlined,
                                  ),
                                  onPressed: _busy ? null : () => _remove(m),
                                )
                              : null,
                        ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 16),
            _card(
              title: 'Invite someone',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Give them this code. They enter it under Household > '
                    'Join a household. It works for 24 hours.',
                    style: TextStyle(color: Ft.inkSoft),
                  ),
                  const SizedBox(height: 12),
                  if (_invite != null) ...[
                    Semantics(
                      label: 'Invite code ${_invite!.split('').join(' ')}',
                      excludeSemantics: true,
                      child: SelectableText(
                        formatInviteCode(_invite!),
                        key: const Key('household_invite_code'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 34,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 4,
                          color: Ft.ink,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _invite!));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Code copied')),
                        );
                      },
                      icon: const Icon(Icons.copy),
                      label: const Text('Copy code'),
                    ),
                  ],
                  FilledButton(
                    key: const Key('household_make_invite'),
                    style: FilledButton.styleFrom(
                      backgroundColor: Ft.green,
                      minimumSize: const Size.fromHeight(48),
                    ),
                    onPressed: _busy ? null : _makeInvite,
                    child: Text(
                      _invite == null ? 'Get an invite code' : 'Get a new code',
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            if (_isOwner)
              _card(
                title: 'Join a household',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Got a code from someone? Enter it to share their '
                      'fridge. Anything in your fridge now moves over with you.',
                      style: TextStyle(color: Ft.inkSoft),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('household_code_field'),
                      controller: _codeField,
                      textCapitalization: TextCapitalization.characters,
                      autocorrect: false,
                      enableSuggestions: false,
                      maxLength: 7,
                      decoration: const InputDecoration(
                        labelText: 'Invite code',
                        hintText: 'K7R M2Q',
                        border: OutlineInputBorder(),
                        counterText: '',
                      ),
                      onSubmitted: (_) => _join(),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      key: const Key('household_join'),
                      style: FilledButton.styleFrom(
                        backgroundColor: Ft.green,
                        minimumSize: const Size.fromHeight(48),
                      ),
                      onPressed: _busy ? null : _join,
                      child: const Text('Join'),
                    ),
                  ],
                ),
              )
            else
              OutlinedButton.icon(
                key: const Key('household_leave'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Ft.danger,
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: _busy ? null : _leave,
                icon: const Icon(Icons.logout),
                label: const Text('Leave this household'),
              ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.only(top: 16),
                child: Center(child: CircularProgressIndicator()),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _error!,
                    key: const Key('household_error'),
                    style: const TextStyle(color: Ft.danger, fontSize: 15),
                  ),
                ),
              ),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(
                  _message!,
                  style: const TextStyle(color: Ft.greenDark, fontSize: 15),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _card({required String title, required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Ft.card,
        borderRadius: BorderRadius.circular(Ft.radius),
        boxShadow: Ft.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: Ft.ink,
              ),
            ),
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}
