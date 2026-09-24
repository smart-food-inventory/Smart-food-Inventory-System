import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';

/// Builds the database path for [path] inside one user's own space.
String userPath(String uid, String path) => 'users/$uid/$path';

/// A reference to [path] under the signed-in user's data, so each
/// account only sees and changes its own items.
DatabaseReference userRef(String path) {
  final uid = FirebaseAuth.instance.currentUser?.uid;
  if (uid == null) {
    throw StateError('No signed-in user');
  }
  return FirebaseDatabase.instance.ref(userPath(uid, path));
}
