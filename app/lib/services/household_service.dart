import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';

import '../utils/invite_code.dart';
import 'user_db.dart';

/// Messages shown when joining fails. Kept here so tests can match them.
const kInviteInvalid = 'That code is 6 letters and numbers, like K7R M2Q.';
const kInviteNotFound =
    "That code doesn't match any household. Check it and try again.";
const kInviteExpired = 'That code has expired. Ask for a new one.';
const kAlreadyInHousehold = "You're already in this household.";
const kOthersShareYours =
    'Other people share your fridge. They need to leave your household '
    'before you can join another one.';

class HouseholdException implements Exception {
  const HouseholdException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Someone who shares the household's inventory.
class HouseholdMember {
  const HouseholdMember({
    required this.uid,
    required this.name,
    this.isOwner = false,
  });

  final String uid;
  final String name;
  final bool isOwner;
}

/// A short name for a member: their display name, else their email.
String memberName(User? user) {
  final name = user?.displayName?.trim() ?? '';
  if (name.isNotEmpty) return name;
  final email = user?.email?.trim() ?? '';
  if (email.isNotEmpty) return email;
  return 'Household member';
}

/// Shared household inventory (#5, #20).
///
/// A household is named after the account that created it: its data lives
/// at `users/<householdId>/...`, the same place a single user's data always
/// lived, so nothing moves for someone who never shares. Other people join
/// with a 6-letter invite code; they are listed under
/// `users/<householdId>/members/<uid>` and remember which household they are
/// in at `memberships/<uid>`. The database rules let members read and write
/// the household's data, and nobody else.
class HouseholdService {
  HouseholdService({FirebaseDatabase? database, FirebaseAuth? auth})
    : _db = database ?? FirebaseDatabase.instance,
      _auth = auth ?? FirebaseAuth.instance;

  final FirebaseDatabase _db;
  final FirebaseAuth _auth;

  String get _uid {
    final uid = _auth.currentUser?.uid;
    if (uid == null) throw StateError('No signed-in user');
    return uid;
  }

  /// The household [uid] belongs to, updating if they join or leave.
  /// Emits [uid] itself when they're not in anyone else's household.
  Stream<String> watchHouseholdId(String uid) async* {
    await for (final event in _db.ref('memberships/$uid').onValue) {
      final value = event.snapshot.value;
      if (value is! String || value.isEmpty || value == uid) {
        yield uid;
        continue;
      }
      // Still a member? If the owner removed us, reading their household is
      // refused; drop the stale pointer and go back to our own space.
      try {
        final me = await _db.ref('users/$value/members/$uid').get();
        if (me.exists) {
          yield value;
          continue;
        }
      } catch (_) {}
      try {
        await _db.ref('memberships/$uid').remove();
      } catch (_) {}
      yield uid;
    }
  }

  /// Makes a new invite code for the current household, replacing the last
  /// one, valid for [kInviteLifetime].
  Future<String> createInvite() async {
    final uid = _uid;
    final householdId = currentHouseholdId ?? uid;
    final home = _db.ref('users/$householdId');

    final old = await home.child('invite').get();
    if (old.value is String) {
      try {
        await _db.ref('invites/${old.value}').remove();
      } catch (_) {}
    }

    final code = generateInviteCode();
    final expires = DateTime.now().add(kInviteLifetime).millisecondsSinceEpoch;
    await _db.ref('invites/$code').set({
      'household': householdId,
      'expires': expires,
    });
    await home.child('invite').set(code);
    if (householdId == uid) {
      await home.child('profile/name').set(memberName(_auth.currentUser));
    }
    return code;
  }

  /// Joins the household that made [rawCode]. Items already in this
  /// person's own fridge and shopping list move into the household.
  Future<String> join(String rawCode) async {
    final uid = _uid;
    final code = normalizeInviteCode(rawCode);
    if (code == null) throw const HouseholdException(kInviteInvalid);

    final invite = await _db.ref('invites/$code').get();
    final householdId = invite.child('household').value;
    final expires = invite.child('expires').value;
    if (!invite.exists || householdId is! String) {
      throw const HouseholdException(kInviteNotFound);
    }
    if (expires is! num ||
        expires.toInt() < DateTime.now().millisecondsSinceEpoch) {
      throw const HouseholdException(kInviteExpired);
    }
    if (householdId == (currentHouseholdId ?? uid)) {
      throw const HouseholdException(kAlreadyInHousehold);
    }
    final mine = await _db.ref('users/$uid/members').get();
    if (mine.exists && mine.children.isNotEmpty) {
      throw const HouseholdException(kOthersShareYours);
    }

    await _db.ref('users/$householdId/members/$uid').set({
      'code': code,
      'name': memberName(_auth.currentUser),
      'joinedAt': ServerValue.timestamp,
    });

    // Bring my items along, then clear my old space.
    final moves = <String, Object?>{};
    for (final list in const ['fridge_items', 'shopping_cart']) {
      final snap = await _db.ref('users/$uid/$list').get();
      for (final child in snap.children) {
        moves['users/$householdId/$list/${child.key}'] = child.value;
      }
    }
    if (moves.isNotEmpty) {
      await _db.ref().update(moves);
      await _db.ref('users/$uid/fridge_items').remove();
      await _db.ref('users/$uid/shopping_cart').remove();
    }

    await _db.ref('memberships/$uid').set(householdId);
    return householdId;
  }

  /// Leaves the current household. Its items stay with the household; this
  /// person goes back to their own (empty) fridge.
  Future<void> leave() async {
    final uid = _uid;
    final householdId = currentHouseholdId;
    if (householdId == null || householdId == uid) return;
    await _db.ref('users/$householdId/members/$uid').remove();
    await _db.ref('memberships/$uid').remove();
  }

  /// The person who made the household removes someone.
  Future<void> removeMember(String memberUid) async {
    final householdId = currentHouseholdId;
    if (householdId == null) return;
    await _db.ref('users/$householdId/members/$memberUid').remove();
  }

  /// Everyone in the current household, the person who made it first.
  Stream<List<HouseholdMember>> watchMembers() {
    final householdId = currentHouseholdId;
    if (householdId == null) return Stream.value(const []);
    return _db.ref('users/$householdId').onValue.map((event) {
      final snap = event.snapshot;
      final ownerName = snap.child('profile/name').value;
      final members = <HouseholdMember>[
        HouseholdMember(
          uid: householdId,
          name: ownerName is String
              ? ownerName
              : (householdId == _auth.currentUser?.uid
                    ? memberName(_auth.currentUser)
                    : 'Household owner'),
          isOwner: true,
        ),
      ];
      for (final m in snap.child('members').children) {
        final name = m.child('name').value;
        members.add(
          HouseholdMember(
            uid: m.key!,
            name: name is String && name.isNotEmpty ? name : 'Household member',
          ),
        );
      }
      return members;
    });
  }
}
