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
/// Lists that move into a household when someone joins it.
const _movedOnJoin = ['fridge_items', 'shopping_cart', 'history'];

/// Builds the member list from the owner's stored name and the members
/// map (`uid -> name`), updating whenever either changes. Pure, for tests.
Stream<List<HouseholdMember>> combineMembers({
  required String householdId,
  required Stream<Object?> ownerNames,
  required Stream<Map<String, Object?>> members,
  required String fallbackOwnerName,
}) {
  late final StreamController<List<HouseholdMember>> out;
  Object? owner;
  Map<String, Object?>? list;
  final subs = <StreamSubscription<Object?>>[];

  void emit() {
    final current = list;
    if (current == null) return;
    out.add([
      HouseholdMember(
        uid: householdId,
        name: owner is String && (owner as String).isNotEmpty
            ? owner as String
            : fallbackOwnerName,
        isOwner: true,
      ),
      for (final e in current.entries)
        HouseholdMember(
          uid: e.key,
          name: e.value is String && (e.value as String).isNotEmpty
              ? e.value as String
              : 'Household member',
        ),
    ]);
  }

  out = StreamController<List<HouseholdMember>>(
    onListen: () {
      subs
        ..add(
          ownerNames.listen((v) {
            owner = v;
            emit();
          }, onError: out.addError),
        )
        ..add(
          members.listen((v) {
            list = v;
            emit();
          }, onError: out.addError),
        );
    },
    onCancel: () async {
      for (final s in subs) {
        await s.cancel();
      }
    },
  );
  return out.stream;
}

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

    // Bring my items and my eaten / thrown-out history along, then clear my
    // old space.
    final moves = <String, Object?>{};
    for (final list in _movedOnJoin) {
      final snap = await _db.ref('users/$uid/$list').get();
      for (final child in snap.children) {
        moves['users/$householdId/$list/${child.key}'] = child.value;
      }
    }
    if (moves.isNotEmpty) {
      await _db.ref().update(moves);
      for (final list in _movedOnJoin) {
        await _db.ref('users/$uid/$list').remove();
      }
    }

    // An invite I made for my own fridge would now lead to an empty one.
    try {
      final myInvite = await _db.ref('users/$uid/invite').get();
      if (myInvite.value is String) {
        await _db.ref('invites/${myInvite.value}').remove();
      }
      await _db.ref('users/$uid/invite').remove();
    } catch (_) {}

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
  ///
  /// Listens only to the member list and the owner's name, not the whole
  /// household, so opening this screen doesn't download every item and the
  /// full eaten / thrown-out history.
  Stream<List<HouseholdMember>> watchMembers() {
    final householdId = currentHouseholdId;
    if (householdId == null) return Stream.value(const []);
    final home = _db.ref('users/$householdId');
    final me = _auth.currentUser;
    return combineMembers(
      householdId: householdId,
      ownerNames: home
          .child('profile/name')
          .onValue
          .map((e) => e.snapshot.value),
      members: home
          .child('members')
          .onValue
          .map(
            (e) => {
              for (final m in e.snapshot.children)
                m.key!: m.child('name').value,
            },
          ),
      fallbackOwnerName: householdId == me?.uid
          ? memberName(me)
          : 'Household owner',
    );
  }
}
