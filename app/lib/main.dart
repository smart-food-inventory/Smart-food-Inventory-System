import 'dart:async';

import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';

import 'app.dart';
import 'firebase_options.dart';
import 'services/label_reader.dart';
import 'services/offline_sync.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Start waking the scan server now, so it is up by the time someone gets
  // to Add or Scan produce (it can take a minute after a quiet spell).
  unawaited(warmUpLabelReader());
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  enableOfflineCache();
  runApp(const SmartFridgeApp());
}
