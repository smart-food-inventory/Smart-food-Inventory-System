import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:smart_fridge/screens/scan_screen.dart';

void main() {
  group('cameraErrorMessage', () {
    test('a denied permission points to the settings', () {
      expect(
        cameraErrorMessage(MobileScannerErrorCode.permissionDenied),
        contains('settings'),
      );
    });

    test('a device without a camera says so', () {
      expect(
        cameraErrorMessage(MobileScannerErrorCode.unsupported),
        'This device does not have a camera we can use.',
      );
    });
  });

  group('CameraErrorView', () {
    testWidgets('shows the message and Go back closes the scanner', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const Scaffold(
                    body: CameraErrorView(message: 'No camera here.'),
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('Camera unavailable'), findsOneWidget);
      expect(find.text('No camera here.'), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const Key('camera_error_back'))).height,
        greaterThanOrEqualTo(48),
      );

      await tester.tap(find.byKey(const Key('camera_error_back')));
      await tester.pumpAndSettle();
      expect(find.byType(CameraErrorView), findsNothing);
    });
  });

  group('ScanOverlay', () {
    Future<void> pump(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: ScanOverlay(
              frameSize: Size(280, 160),
              eyebrow: 'BARCODE',
              hint: 'Point the camera at the barcode',
              detail: 'Hold it steady inside the frame.',
            ),
          ),
        ),
      );
    }

    testWidgets('shows the hint under the frame', (tester) async {
      await pump(tester, const Size(430, 900));
      expect(find.text('Point the camera at the barcode'), findsOneWidget);
      expect(find.text('BARCODE'), findsOneWidget);
      final frame = tester.getRect(find.byKey(const Key('scan_frame')));
      final hint = tester.getRect(
        find.text('Point the camera at the barcode'),
      );
      expect(frame.bottom, lessThan(hint.top));
    });

    testWidgets('the frame shrinks to fit a 320 px phone', (tester) async {
      await pump(tester, const Size(320, 640));
      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byKey(const Key('scan_frame'))).width,
        lessThanOrEqualTo(320 - 48),
      );
    });
  });
}
