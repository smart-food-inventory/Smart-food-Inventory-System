import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';

/// Builds the database path for [path] inside one household's space.
String userPath(String householdId, String path) => 'users/$householdId/$path';

String? _householdId;

/// Sets the household the signed-in user belongs to (#5). Called by
/// HouseholdGate; null falls back to the user's own space.
void setHouseholdId(String? id) => _householdId = id;

/// The household whose inventory this user sees. A household is named
/// after the account that created it, so before joining anyone this is
/// simply the user's own uid.
String? get currentHouseholdId =>
    _householdId ?? FirebaseAuth.instance.currentUser?.uid;

/// A reference to [path] under the signed-in user's household, so everyone
/// in the household sees and changes the same items, and nobody else can.
DatabaseReference userRef(String path) {
  final id = currentHouseholdId;
  if (id == null) {
    throw StateError('No signed-in user');
  }
  return FirebaseDatabase.instance.ref(userPath(id, path));
}
