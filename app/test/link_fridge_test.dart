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

  group('LinkFridgeScreen redesign', () {
    Future<void> pumpAt(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _app(
          LinkFridgeScreen(
            scanCode: (_) async => '012345678905',
            link: (_) async {},
            showLinkedFridges: false,
          ),
        ),
      );
    }

    testWidgets('the steps are numbered for screen readers', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpAt(tester, const Size(430, 900));
      expect(
        find.bySemanticsLabel(
          'Step 1. Turn on the fridge screen and join WiFi.',
        ),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel('Step 3. Tap the button below and scan it.'),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('the scan button is at least 48 px tall', (tester) async {
      await pumpAt(tester, const Size(430, 900));
      expect(
        tester.getSize(find.byKey(const Key('link_fridge_scan'))).height,
        greaterThanOrEqualTo(48),
      );
    });

    testWidgets('fits a 320 px phone, error showing', (tester) async {
      await pumpAt(tester, const Size(320, 1000));
      await tester.tap(find.byKey(const Key('link_fridge_scan')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('link_fridge_error')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('stays a phone-width column on the web', (tester) async {
      await pumpAt(tester, const Size(1280, 900));
      expect(
        tester.getSize(find.byKey(const Key('link_fridge_scan'))).width,
        lessThanOrEqualTo(560),
      );
    });

    testWidgets('the back arrow closes the screen', (tester) async {
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      const LinkFridgeScreen(showLinkedFridges: false),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('link_fridge_back')));
      await tester.pumpAndSettle();
      expect(find.byType(LinkFridgeScreen), findsNothing);
    });
  });

  group('LinkedFridgeList', () {
    Future<void> pumpList(
      WidgetTester tester, {
      required List<String>? ids,
      Object? error,
      ValueChanged<String>? onUnlink,
    }) {
      return tester.pumpWidget(
        _app(
          Scaffold(
            body: LinkedFridgeList(
              ids: ids,
              error: error,
              onUnlink: onUnlink ?? (_) {},
            ),
          ),
        ),
      );
    }

    testWidgets('shows a spinner while loading', (tester) async {
      await pumpList(tester, ids: null);
      expect(find.byKey(const Key('linked_fridges_loading')), findsOneWidget);
    });

    testWidgets('says when no fridge is linked', (tester) async {
      await pumpList(tester, ids: const []);
      expect(find.byKey(const Key('linked_fridges_empty')), findsOneWidget);
      expect(find.text('No fridge linked yet.'), findsOneWidget);
    });

    testWidgets('says when the list cannot be loaded', (tester) async {
      await pumpList(tester, ids: null, error: Exception('offline'));
      expect(find.byKey(const Key('linked_fridges_error')), findsOneWidget);
    });

    testWidgets('lists fridges and unlinks the one tapped', (tester) async {
      final unlinked = <String>[];
      await pumpList(
        tester,
        ids: const ['abcdef123', 'xyz'],
        onUnlink: unlinked.add,
      );
      expect(find.text('Device abcdef'), findsOneWidget);
      expect(find.text('Device xyz'), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const Key('unlink_xyz'))).height,
        greaterThanOrEqualTo(48),
      );
      await tester.tap(find.byKey(const Key('unlink_xyz')));
      await tester.pump();
      expect(unlinked, ['xyz']);
    });
  });
}
