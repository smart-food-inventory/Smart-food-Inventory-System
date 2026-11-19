import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/services/household_service.dart';

void main() {
  late StreamController<Object?> owner;
  late StreamController<Map<String, Object?>> members;

  setUp(() {
    owner = StreamController<Object?>();
    members = StreamController<Map<String, Object?>>();
  });

  tearDown(() {
    owner.close();
    members.close();
  });

  Stream<List<HouseholdMember>> watch() => combineMembers(
    householdId: 'owner1',
    ownerNames: owner.stream,
    members: members.stream,
    fallbackOwnerName: 'Household owner',
  );

  List<String> names(List<HouseholdMember> list) => [
    for (final m in list) '${m.isOwner ? '*' : ''}${m.name}',
  ];

  test('owner first, then members, and updates as people join', () async {
    final seen = <List<String>>[];
    final sub = watch().listen((l) => seen.add(names(l)));
    addTearDown(sub.cancel);

    owner.add('Arath');
    members.add({});
    await pumpEventQueue();
    members.add({'u2': 'Aaron'});
    await pumpEventQueue();

    expect(seen, [
      ['*Arath'],
      ['*Arath', 'Aaron'],
    ]);
  });

  test('waits for the member list before showing anything', () async {
    final seen = <List<String>>[];
    final sub = watch().listen((l) => seen.add(names(l)));
    addTearDown(sub.cancel);
    owner.add('Arath');
    await pumpEventQueue();
    expect(seen, isEmpty);
  });

  test('missing names fall back to readable ones', () async {
    final first = watch().first;
    owner.add(null);
    members.add({'u2': '', 'u3': 42});
    expect(names(await first), [
      '*Household owner',
      'Household member',
      'Household member',
    ]);
  });

  test('ids are kept so the owner can remove the right person', () async {
    final first = watch().first;
    owner.add('Arath');
    members.add({'u2': 'Aaron'});
    final list = await first;
    expect(list.map((m) => m.uid), ['owner1', 'u2']);
    expect(list.first.isOwner, isTrue);
    expect(list.last.isOwner, isFalse);
  });
}
