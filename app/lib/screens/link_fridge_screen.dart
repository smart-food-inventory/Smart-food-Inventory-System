import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../services/fridge_link.dart';
import '../services/user_db.dart';
import '../theme/freshtrack.dart';

typedef ScanLinkCode = Future<String?> Function(BuildContext context);
typedef LinkDevice = Future<void> Function(String deviceId);

/// Link-Fridge-Screen: scan the QR code on the fridge screen once, and the
/// fridge shows this account's inventory from then on. No password is typed
/// on the fridge.
///
/// Scanning and linking can be swapped out so the screen is widget-testable
/// without a camera or a database.
class LinkFridgeScreen extends StatefulWidget {
  const LinkFridgeScreen({
    super.key,
    this.scanCode,
    this.link,
    this.unlink,
    this.showLinkedFridges = true,
  });

  final ScanLinkCode? scanCode;
  final LinkDevice? link;
  final LinkDevice? unlink;

  /// Tests turn this off; the list needs Firebase.
  final bool showLinkedFridges;

  @override
  State<LinkFridgeScreen> createState() => _LinkFridgeScreenState();
}

class _LinkFridgeScreenState extends State<LinkFridgeScreen> {
  bool _busy = false;
  String? _error;
  String? _success;

  static Future<String?> _openScanner(BuildContext context) {
    return Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => const _LinkScanner()));
  }

  Future<void> _scanAndLink() async {
    final ScanLinkCode scan = widget.scanCode ?? _openScanner;
    final raw = await scan(context);
    if (raw == null || !mounted) return;

    final deviceId = deviceIdFromLinkCode(raw);
    if (deviceId == null) {
      setState(() {
        _success = null;
        _error =
            'That is not a fridge code. Scan the QR code shown on the '
            'fridge screen.';
      });
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _success = null;
    });
    try {
      final LinkDevice link = widget.link ?? linkFridge;
      await link(deviceId);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _success = 'Fridge linked! It will show your items in a few seconds.';
      });
    } on FirebaseException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.code == 'permission-denied'
            ? kFridgeOwnedElsewhere
            : 'Could not link the fridge. Check your connection and try again';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error =
            'Could not link the fridge. Check your connection and try again';
      });
    }
  }

  Future<void> _unlink(String deviceId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Unlink this fridge?'),
        content: const Text(
          'It will stop showing your items until it is linked again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('unlink_confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Unlink'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final LinkDevice unlink = widget.unlink ?? unlinkFridge;
    try {
      await unlink(deviceId);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Could not unlink. Try again');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Ft.scaffold,
      appBar: AppBar(title: const Text('Link fridge')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              boxShadow: Ft.cardShadow,
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('FRIDGE SCREEN', style: Ft.eyebrow),
                SizedBox(height: 2),
                Text('Show your fridge on the door', style: Ft.heading),
                SizedBox(height: 12),
                _Step(
                  number: '1',
                  text: 'Turn on the fridge screen and join WiFi.',
                ),
                _Step(
                  number: '2',
                  text: 'It shows a QR code that says "Link this fridge".',
                ),
                _Step(number: '3', text: 'Tap the button below and scan it.'),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 52,
            child: ElevatedButton.icon(
              key: const Key('link_fridge_scan'),
              onPressed: _busy ? null : _scanAndLink,
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.qr_code_scanner),
              label: const Text(
                'Scan the fridge code',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            _Notice(
              key: const Key('link_fridge_error'),
              text: _error!,
              color: Ft.danger,
              background: Ft.dangerSoft,
            ),
          ],
          if (_success != null) ...[
            const SizedBox(height: 12),
            _Notice(
              key: const Key('link_fridge_success'),
              text: _success!,
              color: Ft.greenDark,
              background: Ft.greenSoft,
            ),
          ],
          if (widget.showLinkedFridges) ...[
            const SizedBox(height: 24),
            const Text('Linked fridges', style: Ft.sectionTitle),
            const SizedBox(height: 8),
            _LinkedFridges(onUnlink: _unlink),
          ],
        ],
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.number, required this.text});

  final String number;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: Ft.greenSoft,
              shape: BoxShape.circle,
            ),
            child: Text(
              number,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: Ft.greenDark,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 14, color: Ft.inkSoft),
            ),
          ),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({
    super.key,
    required this.text,
    required this.color,
    required this.background,
  });

  final String text;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(Ft.radiusSmall),
      ),
      child: Text(text, style: TextStyle(color: color, fontSize: 13.5)),
    );
  }
}

/// The fridges linked to this account, from `users/<uid>/devices`.
class _LinkedFridges extends StatelessWidget {
  const _LinkedFridges({required this.onUnlink});

  final ValueChanged<String> onUnlink;

  @override
  Widget build(BuildContext context) {
    final DatabaseReference ref;
    try {
      ref = userRef('devices');
    } on StateError {
      return const SizedBox.shrink();
    }
    return StreamBuilder(
      stream: ref.onValue,
      builder: (context, snapshot) {
        final value = snapshot.data?.snapshot.value;
        final ids = value is Map
            ? value.keys.map((k) => k.toString()).toList()
            : <String>[];
        if (ids.isEmpty) {
          return const Text(
            'No fridge linked yet.',
            style: TextStyle(color: Ft.muted),
          );
        }
        return Column(
          children: [
            for (final id in ids)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.kitchen_outlined, color: Ft.green),
                  title: const Text('Fridge screen'),
                  subtitle: Text(
                    'Device ${id.length > 6 ? id.substring(0, 6) : id}',
                  ),
                  trailing: TextButton(
                    key: Key('unlink_$id'),
                    onPressed: () => onUnlink(id),
                    child: const Text('Unlink'),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Camera view that only looks for QR codes and returns the first one.
class _LinkScanner extends StatefulWidget {
  const _LinkScanner();

  @override
  State<_LinkScanner> createState() => _LinkScannerState();
}

class _LinkScannerState extends State<_LinkScanner> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    formats: const [BarcodeFormat.qrCode],
  );

  bool _handled = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final code in capture.barcodes) {
      final value = code.rawValue;
      if (value != null && value.isNotEmpty) {
        _handled = true;
        Navigator.of(context).pop(value);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text('Scan the fridge code'),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(controller: _controller, onDetect: _onDetect),
          IgnorePointer(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 240,
                  height: 240,
                  decoration: BoxDecoration(
                    border: Border.all(color: Ft.green, width: 3),
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                const SizedBox(height: 20),
                const Text(
                  'Point the camera at the code on the fridge screen',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
