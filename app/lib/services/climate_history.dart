import 'package:firebase_database/firebase_database.dart';

import '../utils/climate.dart';
import 'user_db.dart';

/// The last [limit] 30-minute climate windows for the signed-in household,
/// from `users/<householdId>/climate/history`.
///
/// Until the main terminal and fridge screen are reflashed they still write
/// to the shared `bme/history`, so that path is used while the household's
/// own history is empty.
Stream<List<ClimateWindow>> climateHistory(int limit) {
  Stream<List<ClimateWindow>> read(String path) => FirebaseDatabase.instance
      .ref(path)
      .orderByKey()
      .limitToLast(limit)
      .onValue
      .map((e) => windowsFromSnapshot(e.snapshot.value));

  final id = currentHouseholdId;
  if (id == null) return read('bme/history');
  return withFallback(
    read(userPath(id, 'climate/history')),
    () => read('bme/history'),
  );
}
