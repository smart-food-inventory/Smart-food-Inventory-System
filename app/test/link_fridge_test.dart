import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/screens/link_fridge_screen.dart';
import 'package:smart_fridge/services/fridge_link.dart';

Widget _app(Widget child) => MaterialApp(home: child);

void main() {
  group('deviceIdFromLinkCode', () {
    test('reads the device id from a fridge code', () {
      expect(deviceIdFromLinkCode('FRESHTRACK-LINK:Xq3pL8vY'), 'Xq3pL8vY');
    });

    test('ignores spaces around the code', () {
      expect(deviceIdFromLinkCode('  FRESHTRACK-LINK:abc123 \n'), 'abc123');
    });

    test('rejects product barcodes and other QR codes', () {
      expect(deviceIdFromLinkCode('012345678905'), isNull);
      expect(deviceIdFromLinkCode('https://example.com'), isNull);
      expect(deviceIdFromLinkCode(null), isNull);
    });

    test('rejects an empty id or one with database path characters', () {
      expect(deviceIdFromLinkCode('FRESHTRACK-LINK:'), isNull);
      expect(deviceIdFromLinkCode('FRESHTRACK-LINK:a/b'), isNull);
      expect(deviceIdFromLinkCode('FRESHTRACK-LINK:a.b'), isNull);
    });
  });

  group('LinkFridgeScreen', () {
    testWidgets('links the scanned fridge and says so', (tester) async {
      String? linked;
      await tester.pumpWidget(
        _app(
          LinkFridgeScreen(
            scanCode: (_) async => 'FRESHTRACK-LINK:dev42',
            link: (id) async {
              linked = id;
            },
            showLinkedFridges: false,
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('link_fridge_scan')));
      await tester.pumpAndSettle();

      expect(linked, 'dev42');
      expect(find.byKey(const Key('link_fridge_success')), findsOneWidget);
    });

    testWidgets('explains when the code is not a fridge code', (tester) async {
      var called = false;
      await tester.pumpWidget(
        _app(
          LinkFridgeScreen(
            scanCode: (_) async => '012345678905',
            link: (_) async {
              called = true;
            },
            showLinkedFridges: false,
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('link_fridge_scan')));
      await tester.pumpAndSettle();

      expect(called, isFalse);
      expect(find.textContaining('not a fridge code'), findsOneWidget);
    });

    testWidgets('says when the fridge belongs to another account', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          LinkFridgeScreen(
            scanCode: (_) async => 'FRESHTRACK-LINK:dev42',
            link: (_) async => throw FirebaseException(
              plugin: 'firebase_database',
              code: 'permission-denied',
            ),
            showLinkedFridges: false,
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('link_fridge_scan')));
      await tester.pumpAndSettle();

      expect(find.text(kFridgeOwnedElsewhere), findsOneWidget);
    });

    testWidgets('does nothing when the scan is cancelled', (tester) async {
      var called = false;
      await tester.pumpWidget(
        _app(
          LinkFridgeScreen(
            scanCode: (_) async => null,
            link: (_) async {
              called = true;
            },
            showLinkedFridges: false,
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('link_fridge_scan')));
      await tester.pumpAndSettle();

      expect(called, isFalse);
      expect(find.byKey(const Key('link_fridge_error')), findsNothing);
    });
  });
}
