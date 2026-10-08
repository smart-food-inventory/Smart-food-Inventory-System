import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';

/// What the fridge screen puts in front of its device id in the QR code.
/// Must match LINK_PREFIX in firmware/fridge_screen/config.h.
const String kFridgeLinkPrefix = 'FRESHTRACK-LINK:';

/// Shown when the fridge is already linked to someone else.
const String kFridgeOwnedElsewhere =
    'This fridge is linked to another account. Unlink it on the fridge '
    '(Settings > Unlink this fridge), then scan again.';

/// Reads the device id out of a scanned fridge QR code.
///
/// Returns null for anything that is not a FreshTrack fridge code, so a
/// product barcode or a random QR code is never treated as a fridge.
String? deviceIdFromLinkCode(String? raw) {
  if (raw == null) return null;
  final value = raw.trim();
  if (!value.startsWith(kFridgeLinkPrefix)) return null;
  final id = value.substring(kFridgeLinkPrefix.length).trim();
  if (id.isEmpty || id.length > 128) return null;
  // Database keys cannot contain these characters.
  if (RegExp(r'[.#$\[\]/]').hasMatch(id)) return null;
  return id;
}

/// Links a fridge screen to the signed-in account.
///
/// The fridge watches `devices/<id>/owner`; as soon as it holds this
/// account's uid, the database rules let the fridge read and write this
/// account's `users/<uid>/...` data, and it shows the inventory.
Future<void> linkFridge(String deviceId) async {
  final uid = FirebaseAuth.instance.currentUser?.uid;
  if (uid == null) throw StateError('No signed-in user');
  final db = FirebaseDatabase.instance;
  await db.ref('devices/$deviceId/owner').set(uid);
  await db.ref('users/$uid/devices/$deviceId').set({
    'linkedAt': ServerValue.timestamp,
  });
}

/// Removes the link from both sides. The fridge goes back to its QR code.
Future<void> unlinkFridge(String deviceId) async {
  final uid = FirebaseAuth.instance.currentUser?.uid;
  if (uid == null) throw StateError('No signed-in user');
  final db = FirebaseDatabase.instance;
  await db.ref('devices/$deviceId/owner').remove();
  await db.ref('users/$uid/devices/$deviceId').remove();
}
