import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../theme/freshtrack.dart';

/// Opens the camera and returns the first product barcode it reads.
///
/// Pops with the barcode's raw value (for example "012345678905"), or null if
/// the user backs out. Looking the code up and saving it to the inventory are
/// left to the caller, and land in a follow-up to issue #13.
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  // Retail product barcodes only. Limiting the formats makes detection faster
  // and stops the scanner picking up QR codes or shipping labels by mistake.
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    formats: const [
      BarcodeFormat.ean13,
      BarcodeFormat.ean8,
      BarcodeFormat.upcA,
      BarcodeFormat.upcE,
    ],
  );

  bool _handled = false;

  /// Set once the camera fails, so the frame stops covering the message.
  bool _cameraFailed = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    // The scanner can report the same code several times per second. Only
    // act on the first one so we pop exactly once.
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue;
      if (value != null && value.isNotEmpty) {
        _handled = true;
        Navigator.of(context).pop(value);
        return;
      }
    }
  }

  Widget _buildError(MobileScannerException error) {
    debugPrint(
      'Scanner error: ${error.errorCode.name} ${error.errorDetails?.message}',
    );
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
      appBar: scannerAppBar('Scan a barcode'),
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
              frameSize: Size(280, 160),
              eyebrow: 'BARCODE',
              hint: 'Point the camera at the barcode',
              detail: 'Hold it steady inside the frame.',
            ),
        ],
      ),
    );
  }
}

/// Dark app bar used over the camera screens.
PreferredSizeWidget scannerAppBar(String title) {
  return AppBar(
    title: Text(title),
    backgroundColor: Colors.black,
    foregroundColor: Colors.white,
    titleTextStyle: const TextStyle(
      fontFamily: Ft.fontFamily,
      fontSize: 18,
      fontWeight: FontWeight.w800,
      color: Colors.white,
      letterSpacing: -0.3,
    ),
  );
}

/// What to tell the user when the camera won't start.
String cameraErrorMessage(MobileScannerErrorCode code, {String? details}) {
  switch (code) {
    case MobileScannerErrorCode.permissionDenied:
      return 'Camera access was denied. Allow camera access for this '
          'app in your settings, then try again.';
    case MobileScannerErrorCode.unsupported:
      return 'This device does not have a camera we can use.';
    default:
      return 'The camera could not start. Please try again.\n'
          '(${code.name}: ${details ?? ""})';
  }
}

/// Green corner marks around the target area plus a hint card at the
/// bottom, drawn over the camera preview. Also used by Link fridge.
class ScanOverlay extends StatelessWidget {
  const ScanOverlay({
    super.key,
    required this.frameSize,
    required this.eyebrow,
    required this.hint,
    this.detail,
  });

  final Size frameSize;
  final String eyebrow;
  final String hint;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            // Never wider than the screen minus a margin (320 px phones).
            final width = math.max(
              80.0,
              math.min(frameSize.width, box.maxWidth - 48),
            );
            final height = frameSize.height * (width / frameSize.width);
            return Column(
              children: [
                Expanded(
                  child: Center(
                    child: SizedBox(
                      key: const Key('scan_frame'),
                      width: width,
                      height: height,
                      child: const CustomPaint(
                        painter: _CornersPainter(color: Ft.mint),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                      decoration: BoxDecoration(
                        color: Ft.forest.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(Ft.radius),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            eyebrow,
                            style: Ft.eyebrow.copyWith(color: Ft.mint),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            hint,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (detail != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              detail!,
                              style: const TextStyle(
                                color: Color(0xCCFFFFFF),
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Four rounded corner brackets, like a camera viewfinder.
class _CornersPainter extends CustomPainter {
  const _CornersPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 4
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final w = size.width;
    final h = size.height;
    final len = math.max(16.0, math.min(32.0, size.shortestSide / 4));
    const r = 14.0;
    const corner = Radius.circular(r);
    final path = Path()
      ..moveTo(0, len)
      ..lineTo(0, r)
      ..arcToPoint(const Offset(r, 0), radius: corner)
      ..lineTo(len, 0)
      ..moveTo(w - len, 0)
      ..lineTo(w - r, 0)
      ..arcToPoint(Offset(w, r), radius: corner)
      ..lineTo(w, len)
      ..moveTo(w, h - len)
      ..lineTo(w, h - r)
      ..arcToPoint(Offset(w - r, h), radius: corner)
      ..lineTo(w - len, h)
      ..moveTo(len, h)
      ..lineTo(r, h)
      ..arcToPoint(Offset(0, h - r), radius: corner)
      ..lineTo(0, h - len);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_CornersPainter oldDelegate) => oldDelegate.color != color;
}

/// Shown instead of the preview when the camera cannot start, with a way
/// back to the previous screen.
class CameraErrorView extends StatelessWidget {
  const CameraErrorView({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: Ft.forest,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      color: Color(0x1FFFFFFF),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.no_photography_outlined,
                      size: 28,
                      color: Ft.mint,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Semantics(
                    header: true,
                    child: const Text(
                      'Camera unavailable',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    message,
                    key: const Key('camera_error_message'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Color(0xE6FFFFFF),
                      fontSize: 14,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton(
                      key: const Key('camera_error_back'),
                      onPressed: () => Navigator.of(context).maybePop(),
                      style: FilledButton.styleFrom(
                        backgroundColor: Ft.mint,
                        foregroundColor: Ft.forest,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(Ft.radiusSmall),
                        ),
                        textStyle: const TextStyle(
                          fontFamily: Ft.fontFamily,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      child: const Text('Go back'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
