import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../services/fridge_link.dart';
import '../services/user_db.dart';
import '../theme/freshtrack.dart';
import 'scan_screen.dart';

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
    return Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => const _LinkScanner()));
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

  static const _maxContentWidth = 560.0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Ft.scaffold,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            // Phone-width column on tablets and the web, like Add Item.
            final side = box.maxWidth > _maxContentWidth + 32
                ? (box.maxWidth - _maxContentWidth) / 2
                : 16.0;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(side, 8, side, 8),
                  child: const _Header(),
                ),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(side, 4, side, 24),
                    children: [
                      const _IntroPanel(),
                      const SizedBox(height: 12),
                      _buildStepsCard(),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        _Notice(
                          key: const Key('link_fridge_error'),
                          text: _error!,
                          icon: Icons.error_outline,
                          color: Ft.danger,
                          background: Ft.dangerSoft,
                        ),
                      ],
                      if (_success != null) ...[
                        const SizedBox(height: 12),
                        _Notice(
                          key: const Key('link_fridge_success'),
                          text: _success!,
                          icon: Icons.check_circle_outline,
                          color: Ft.greenDark,
                          background: Ft.greenSoft,
                        ),
                      ],
                      if (widget.showLinkedFridges) ...[
                        const SizedBox(height: 12),
                        _LinkedFridges(onUnlink: _unlink),
                      ],
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildStepsCard() {
    return _SectionCard(
      title: 'How to link',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Step(
            number: 1,
            text: 'Turn on the fridge screen and join WiFi.',
          ),
          const _Step(
            number: 2,
            text: 'It shows a QR code that says "Link this fridge".',
          ),
          const _Step(
            number: 3,
            text: 'Tap the button below and scan it.',
            isLast: true,
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 52,
            child: ElevatedButton.icon(
              key: const Key('link_fridge_scan'),
              onPressed: _busy ? null : _scanAndLink,
              style: ElevatedButton.styleFrom(
                backgroundColor: Ft.green,
                foregroundColor: Colors.white,
                disabledBackgroundColor: Ft.green.withValues(alpha: 0.55),
                disabledForegroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(Ft.radiusSmall),
                ),
                textStyle: const TextStyle(
                  fontFamily: Ft.fontFamily,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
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
              label: Text(_busy ? 'Linking...' : 'Scan the fridge code'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Back arrow, eyebrow and title, the same header as the Add Item screen.
class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();
    return Row(
      children: [
        if (canPop) ...[
          IconButton(
            key: const Key('link_fridge_back'),
            tooltip: 'Back',
            style: IconButton.styleFrom(
              backgroundColor: Ft.card,
              foregroundColor: Ft.ink,
              minimumSize: const Size(48, 48),
              side: const BorderSide(color: Ft.borderSoft),
            ),
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back_rounded, size: 20),
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('FRIDGE SCREEN', style: Ft.eyebrow),
              const SizedBox(height: 2),
              Semantics(
                header: true,
                child: const Text('Link fridge', style: Ft.heading),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Dark green panel at the top, in the style of the Fridge summary.
class _IntroPanel extends StatelessWidget {
  const _IntroPanel();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Ft.forest,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: const Color(0x1FFFFFFF),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(Icons.qr_code_2, size: 26, color: Ft.mint),
            ),
          ),
          const SizedBox(width: 14),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Show your items on the fridge door',
                  style: TextStyle(
                    fontSize: 18,
                    height: 1.2,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                    letterSpacing: -0.3,
                  ),
                ),
                SizedBox(height: 6),
                Text(
                  'Scan the code on the fridge screen once. No password is '
                  'typed on the fridge.',
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.35,
                    fontWeight: FontWeight.w500,
                    color: Color(0xCCFFFFFF),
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

/// White rounded card with a heading.
class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Ft.card,
        borderRadius: BorderRadius.circular(Ft.radius),
        border: Border.all(color: Ft.borderSoft),
        boxShadow: Ft.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(title, style: Ft.sectionTitle),
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}

/// One numbered step, with a thin line down to the next one.
class _Step extends StatelessWidget {
  const _Step({required this.number, required this.text, this.isLast = false});

  final int number;
  final String text;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Step $number. $text',
      excludeSemantics: true,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 28,
              child: Column(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      color: Ft.greenDark,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '$number',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  if (!isLast)
                    Expanded(
                      child: Container(
                        width: 2,
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        color: Ft.greenSoft,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(top: 4, bottom: isLast ? 0 : 16),
                child: Text(
                  text,
                  style: const TextStyle(
                    fontSize: 14.5,
                    height: 1.35,
                    fontWeight: FontWeight.w500,
                    color: Ft.ink,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Tinted message box with an icon, for errors and confirmations.
class _Notice extends StatelessWidget {
  const _Notice({
    super.key,
    required this.text,
    required this.icon,
    required this.color,
    required this.background,
  });

  final String text;
  final IconData icon;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(Ft.radiusSmall),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  color: color,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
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
    return _SectionCard(
      title: 'Linked fridges',
      child: StreamBuilder<DatabaseEvent>(
        stream: ref.onValue,
        builder: (context, snapshot) {
          final value = snapshot.data?.snapshot.value;
          return LinkedFridgeList(
            ids: snapshot.hasData
                ? (value is Map
                      ? value.keys.map((k) => k.toString()).toList()
                      : <String>[])
                : null,
            error: snapshot.error,
            onUnlink: onUnlink,
          );
        },
      ),
    );
  }
}

/// The rows inside the Linked fridges card. [ids] is null while loading.
/// Kept apart from the database so the states can be tested.
class LinkedFridgeList extends StatelessWidget {
  const LinkedFridgeList({
    super.key,
    required this.ids,
    required this.onUnlink,
    this.error,
  });

  final List<String>? ids;
  final ValueChanged<String> onUnlink;
  final Object? error;

  @override
  Widget build(BuildContext context) {
    if (error != null) {
      return const _Notice(
        key: Key('linked_fridges_error'),
        text:
            'Could not load your linked fridges. Check your connection '
            'and try again.',
        icon: Icons.cloud_off_outlined,
        color: Ft.danger,
        background: Ft.dangerSoft,
      );
    }
    final list = ids;
    if (list == null) {
      return const Padding(
        key: Key('linked_fridges_loading'),
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: Ft.green,
              semanticsLabel: 'Loading linked fridges',
            ),
          ),
        ),
      );
    }
    if (list.isEmpty) {
      return Row(
        key: const Key('linked_fridges_empty'),
        children: [
          ExcludeSemantics(
            child: Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Ft.field,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.kitchen_outlined,
                size: 20,
                color: Ft.muted,
              ),
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'No fridge linked yet.',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: Ft.ink,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Scan the code above and it shows up here.',
                  style: TextStyle(fontSize: 13, color: Ft.muted),
                ),
              ],
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < list.length; i++) ...[
          if (i > 0) const Divider(height: 1, color: Ft.borderSoft),
          _FridgeRow(id: list[i], onUnlink: () => onUnlink(list[i])),
        ],
      ],
    );
  }
}

class _FridgeRow extends StatelessWidget {
  const _FridgeRow({required this.id, required this.onUnlink});

  final String id;
  final VoidCallback onUnlink;

  @override
  Widget build(BuildContext context) {
    final short = id.length > 6 ? id.substring(0, 6) : id;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: Row(
        children: [
          ExcludeSemantics(
            child: Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Ft.greenSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.kitchen_outlined,
                size: 20,
                color: Ft.greenDark,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Fridge screen',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: Ft.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Device $short',
                  style: const TextStyle(fontSize: 12.5, color: Ft.muted),
                ),
              ],
            ),
          ),
          TextButton(
            key: Key('unlink_$id'),
            onPressed: onUnlink,
            style: TextButton.styleFrom(
              foregroundColor: Ft.danger,
              minimumSize: const Size(48, 48),
              textStyle: const TextStyle(
                fontFamily: Ft.fontFamily,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
            child: Text('Unlink', semanticsLabel: 'Unlink fridge $short'),
          ),
        ],
      ),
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
  bool _cameraFailed = false;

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

  Widget _buildError(MobileScannerException error) {
    if (!_cameraFailed) {
      // Can't setState while the scanner is building, so wait a frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _cameraFailed = true);
      });
    }
    return CameraErrorView(
      message: cameraErrorMessage(
        error.errorCode,
        details: error.errorDetails?.message,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: scannerAppBar('Scan the fridge code'),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
            errorBuilder: (context, error) => _buildError(error),
          ),
          if (!_cameraFailed)
            const ScanOverlay(
              frameSize: Size(240, 240),
              eyebrow: 'FRIDGE CODE',
              hint: 'Point the camera at the code on the fridge screen',
              detail: 'It is the QR code under "Link this fridge".',
            ),
        ],
      ),
    );
  }
}
