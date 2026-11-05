import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/services/offline_sync.dart';
import 'package:smart_fridge/widgets/offline_banner.dart';

void main() {
  group('queuedWrite', () {
    test('returns true when the server confirms in time', () async {
      final ok = await queuedWrite(Future<void>.value());
      expect(ok, isTrue);
    });

    test('passes on an error the server returns in time', () async {
      expect(
        queuedWrite(Future<void>.error(StateError('permission-denied'))),
        throwsStateError,
      );
    });

    test('returns false instead of hanging when offline', () async {
      final never = Completer<void>();
      final ok = await queuedWrite(
        never.future,
        wait: const Duration(milliseconds: 50),
      );
      expect(ok, isFalse);
    });

    test('a late error after going online does not throw', () async {
      final later = Completer<void>();
      final ok = await queuedWrite(
        later.future,
        wait: const Duration(milliseconds: 20),
      );
      expect(ok, isFalse);
      later.completeError(StateError('late'));
      await Future<void>.delayed(Duration.zero);
    });
  });

  group('OfflineBanner', () {
    Future<StreamController<bool>> pump(WidgetTester tester) async {
      final connected = StreamController<bool>();
      addTearDown(connected.close);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OfflineBanner(
              connected: connected.stream,
              gracePeriod: const Duration(seconds: 1),
            ),
          ),
        ),
      );
      return connected;
    }

    testWidgets('hidden while connected', (tester) async {
      final c = await pump(tester);
      c.add(true);
      await tester.pump(const Duration(seconds: 2));
      expect(find.byKey(const Key('offline_banner')), findsNothing);
    });

    testWidgets('a short drop does not flash the banner', (tester) async {
      final c = await pump(tester);
      c.add(false);
      await tester.pump(const Duration(milliseconds: 500));
      c.add(true);
      await tester.pump(const Duration(seconds: 2));
      expect(find.byKey(const Key('offline_banner')), findsNothing);
    });

    testWidgets('shows after staying offline, hides when back', (tester) async {
      final c = await pump(tester);
      c.add(false);
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(find.text(kOfflineMessage), findsOneWidget);

      c.add(true);
      await tester.pump(); // deliver the event
      await tester.pump(); // rebuild
      expect(find.byKey(const Key('offline_banner')), findsNothing);
    });

    testWidgets('no Firebase (tests) means no banner and no crash', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: OfflineBanner())),
      );
      await tester.pump(const Duration(seconds: 4));
      expect(find.byKey(const Key('offline_banner')), findsNothing);
    });
  });
}
