import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/screens/household_screen.dart';
import 'package:smart_fridge/services/household_service.dart';
import 'package:smart_fridge/services/user_db.dart';

void main() {
  late List<String> joined;
  late List<String> removed;
  late int leaves;
  late int invites;

  setUp(() {
    joined = [];
    removed = [];
    leaves = 0;
    invites = 0;
  });

  Future<void> pump(
    WidgetTester tester, {
    required String me,
    required String household,
    List<HouseholdMember> people = const [],
    Stream<List<HouseholdMember>>? members,
    JoinHousehold? join,
    Size size = const Size(430, 1600),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: HouseholdScreen(
          myUid: me,
          householdId: household,
          members: members ?? Stream.value(people),
          createInvite: () async {
            invites++;
            return 'K7RM2Q';
          },
          join: join ?? (code) async => joined.add(code),
          leave: () async => leaves++,
          removeMember: (uid) async => removed.add(uid),
        ),
      ),
    );
    await tester.pump();
  }

  const owner = HouseholdMember(uid: 'me', name: 'Ana', isOwner: true);
  const sam = HouseholdMember(uid: 'sam', name: 'Sam');

  testWidgets('lists everyone and marks you', (tester) async {
    await pump(tester, me: 'me', household: 'me', people: [owner, sam]);
    expect(find.text('Ana (you)'), findsOneWidget);
    expect(find.text('Sam'), findsOneWidget);
    expect(find.text('Started this household'), findsOneWidget);
  });

  testWidgets('getting an invite shows the code split in two', (tester) async {
    await pump(tester, me: 'me', household: 'me', people: [owner]);
    await tester.tap(find.byKey(const Key('household_make_invite')));
    await tester.pumpAndSettle();
    expect(invites, 1);
    final code = tester.widget<SelectableText>(
      find.byKey(const Key('household_invite_code')),
    );
    expect(code.data, 'K7R M2Q');
  });

  testWidgets('joining with a badly typed code says what a code looks like', (
    tester,
  ) async {
    await pump(tester, me: 'me', household: 'me', people: [owner]);
    await tester.enterText(
      find.byKey(const Key('household_code_field')),
      'abc',
    );
    await tester.tap(find.byKey(const Key('household_join')));
    await tester.pump();
    expect(joined, isEmpty);
    expect(find.text(kInviteInvalid), findsOneWidget);
  });

  testWidgets('joining with a good code passes it on', (tester) async {
    await pump(tester, me: 'me', household: 'me', people: [owner]);
    await tester.enterText(
      find.byKey(const Key('household_code_field')),
      'k7r m2q',
    );
    await tester.tap(find.byKey(const Key('household_join')));
    await tester.pumpAndSettle();
    expect(joined, ['k7r m2q']);
  });

  testWidgets('an expired code shows the reason', (tester) async {
    await pump(
      tester,
      me: 'me',
      household: 'me',
      people: [owner],
      join: (_) async => throw const HouseholdException(kInviteExpired),
    );
    await tester.enterText(
      find.byKey(const Key('household_code_field')),
      'K7RM2Q',
    );
    await tester.tap(find.byKey(const Key('household_join')));
    await tester.pumpAndSettle();
    expect(find.text(kInviteExpired), findsOneWidget);
  });

  testWidgets('a member can leave after confirming', (tester) async {
    const ana = HouseholdMember(uid: 'ana', name: 'Ana', isOwner: true);
    const me = HouseholdMember(uid: 'me', name: 'Ben');
    await pump(tester, me: 'me', household: 'ana', people: [ana, me]);
    expect(find.byKey(const Key('household_join')), findsNothing);
    await tester.tap(find.byKey(const Key('household_leave')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('household_leave_confirm')));
    await tester.pumpAndSettle();
    expect(leaves, 1);
  });

  testWidgets('only the creator can remove someone', (tester) async {
    await pump(tester, me: 'me', household: 'me', people: [owner, sam]);
    await tester.tap(find.byKey(const Key('household_remove_sam')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('household_remove_confirm')));
    await tester.pumpAndSettle();
    expect(removed, ['sam']);
  });

  testWidgets('members see no remove buttons', (tester) async {
    const ana = HouseholdMember(uid: 'ana', name: 'Ana', isOwner: true);
    await pump(tester, me: 'sam', household: 'ana', people: [ana, sam]);
    expect(find.byKey(const Key('household_remove_sam')), findsNothing);
  });


  group('redesign', () {
    testWidgets('the copy button puts the invite code on the clipboard', (
      tester,
    ) async {
      final copied = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      await pump(tester, me: 'me', household: 'me', people: [owner]);
      expect(find.byKey(const Key('household_copy_code')), findsNothing);
      await tester.tap(find.byKey(const Key('household_make_invite')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('household_invite_panel')), findsOneWidget);
      await tester.tap(find.byKey(const Key('household_copy_code')));
      await tester.pumpAndSettle();
      expect(copied, ['K7RM2Q']);
      expect(find.text('Code copied'), findsOneWidget);
    });

    testWidgets('the invite code is read out letter by letter', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pump(tester, me: 'me', household: 'me', people: [owner]);
      await tester.tap(find.byKey(const Key('household_make_invite')));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Invite code K 7 R M 2 Q'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('shows a spinner while the people load', (tester) async {
      final members = StreamController<List<HouseholdMember>>();
      addTearDown(members.close);
      await pump(tester, me: 'me', household: 'me', members: members.stream);
      expect(
        find.byKey(const Key('household_members_loading')),
        findsOneWidget,
      );
    });

    testWidgets('says so when the people cannot be loaded', (tester) async {
      await pump(
        tester,
        me: 'me',
        household: 'me',
        members: Stream<List<HouseholdMember>>.error(Exception('offline')),
      );
      await tester.pump();
      expect(find.byKey(const Key('household_members_error')), findsOneWidget);
    });

    testWidgets('the back arrow closes the screen', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => HouseholdScreen(
                    myUid: 'me',
                    householdId: 'me',
                    members: Stream.value(const [owner]),
                    createInvite: () async => 'K7RM2Q',
                    join: (_) async {},
                    leave: () async {},
                    removeMember: (_) async {},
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
      expect(find.byType(HouseholdScreen), findsOneWidget);

      await tester.tap(find.byKey(const Key('household_back')));
      await tester.pumpAndSettle();
      expect(find.byType(HouseholdScreen), findsNothing);
    });

    testWidgets('buttons are at least 48 px tall', (tester) async {
      await pump(tester, me: 'me', household: 'me', people: [owner, sam]);
      await tester.tap(find.byKey(const Key('household_make_invite')));
      await tester.pumpAndSettle();
      for (final key in [
        'household_make_invite',
        'household_copy_code',
        'household_join',
        'household_remove_sam',
      ]) {
        expect(
          tester.getSize(find.byKey(Key(key))).height,
          greaterThanOrEqualTo(48),
          reason: key,
        );
      }
    });

    testWidgets('fits a 320 px wide phone', (tester) async {
      await pump(
        tester,
        me: 'me',
        household: 'me',
        people: [owner, sam],
        size: const Size(320, 1600),
      );
      await tester.tap(find.byKey(const Key('household_make_invite')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('stays a phone-width column on the web', (tester) async {
      await pump(
        tester,
        me: 'me',
        household: 'me',
        people: [owner],
        size: const Size(1280, 1600),
      );
      expect(
        tester.getSize(find.byKey(const Key('household_join'))).width,
        lessThanOrEqualTo(560),
      );
    });
  });

  test('the household id decides where data lives', () {
    setHouseholdId('house1');
    addTearDown(() => setHouseholdId(null));
    expect(currentHouseholdId, 'house1');
    expect(
      userPath(currentHouseholdId!, 'fridge_items'),
      'users/house1/fridge_items',
    );
  });
}
