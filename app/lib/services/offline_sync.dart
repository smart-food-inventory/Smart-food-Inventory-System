import 'dart:async';

import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';

/// Offline support for the inventory (issue #18).
///
/// On Android and iOS the Realtime Database keeps a copy of the data on the
/// phone and queues writes made while offline, then sends them once the
/// connection returns. Web has no disk cache, so it only gets the banner.
void enableOfflineCache([FirebaseDatabase? database]) {
  if (kIsWeb) return;
  final db = database ?? FirebaseDatabase.instance;
  try {
    db.setPersistenceEnabled(true);
    db.setPersistenceCacheSizeBytes(10 * 1024 * 1024);
  } catch (e) {
    // Must be called before the first read; a hot restart lands here.
    debugPrint('Offline cache not enabled: $e');
  }
}

/// Keeps [ref] cached on the phone even when no screen is showing it.
void keepOffline(DatabaseReference ref) {
  if (kIsWeb) return;
  try {
    ref.keepSynced(true);
  } catch (e) {
    debugPrint('keepSynced failed: $e');
  }
}

/// How long a save waits for the server before treating it as queued.
const kQueuedWriteWait = Duration(seconds: 3);

/// Runs a database write without making the user wait on the network.
///
/// The write is already in the local cache when [write] is created, so the
/// item shows in the list straight away. If the server answers within
/// [wait] the result (or its error) is passed on as usual. If it doesn't,
/// the phone is probably offline: we return and let Firebase send the write
/// when the connection returns. A late error is only logged.
///
/// Returns true if the server confirmed the write, false if it is queued.
Future<bool> queuedWrite(
  Future<void> write, {
  Duration wait = kQueuedWriteWait,
}) async {
  final done = Completer<bool>();
  write.then(
    (_) {
      if (!done.isCompleted) done.complete(true);
    },
    onError: (Object e, StackTrace s) {
      if (!done.isCompleted) {
        done.completeError(e, s);
      } else {
        debugPrint('Queued write failed after going online: $e');
      }
    },
  );
  final timer = Timer(wait, () {
    if (!done.isCompleted) done.complete(false);
  });
  try {
    return await done.future;
  } finally {
    timer.cancel();
  }
}

/// True while this device is connected to the Realtime Database.
Stream<bool> connectionStream([FirebaseDatabase? database]) {
  final db = database ?? FirebaseDatabase.instance;
  return db.ref('.info/connected').onValue.map((e) => e.snapshot.value == true);
}
