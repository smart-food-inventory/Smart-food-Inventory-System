import 'dart:async';

import 'package:flutter/material.dart';

import '../services/offline_sync.dart';

const kOfflineMessage =
    "You're offline. New items are saved on this phone and will sync "
    'when you reconnect.';

/// A strip across the top of the app shown only while offline (#18).
///
/// Waits a moment before appearing, because the database reports
/// "disconnected" for a second or two right after the app starts.
class OfflineBanner extends StatefulWidget {
  const OfflineBanner({
    super.key,
    this.connected,
    this.gracePeriod = const Duration(seconds: 3),
  });

  /// Connection state; defaults to the Realtime Database's own.
  final Stream<bool>? connected;
  final Duration gracePeriod;

  @override
  State<OfflineBanner> createState() => _OfflineBannerState();
}

class _OfflineBannerState extends State<OfflineBanner> {
  StreamSubscription<bool>? _sub;
  Timer? _timer;
  bool _offline = false;

  @override
  void initState() {
    super.initState();
    Stream<bool>? stream = widget.connected;
    if (stream == null) {
      try {
        stream = connectionStream();
      } catch (_) {
        stream = null; // Firebase not set up (tests); never show.
      }
    }
    _sub = stream?.listen(_onConnection, onError: (_) {});
  }

  void _onConnection(bool connected) {
    _timer?.cancel();
    if (connected) {
      if (_offline && mounted) setState(() => _offline = false);
      return;
    }
    _timer = Timer(widget.gracePeriod, () {
      if (mounted) setState(() => _offline = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_offline) return const SizedBox.shrink();
    return Semantics(
      liveRegion: true,
      child: Material(
        key: const Key('offline_banner'),
        color: const Color(0xFF5B4A00),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                const Icon(Icons.cloud_off, color: Colors.white, size: 20),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    kOfflineMessage,
                    style: TextStyle(color: Colors.white, fontSize: 14),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
