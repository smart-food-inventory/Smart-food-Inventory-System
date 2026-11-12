import 'dart:async';

import 'package:flutter/material.dart';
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
    JoinHousehold? join,
  }) async {
    tester.view.physicalSize = const Size(430, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: HouseholdScreen(
          myUid: me,
          householdId: household,
          members: Stream.value(people),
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
