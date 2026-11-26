import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_fridge/services/produce_reader.dart';

const banana = '''
{
  "ok": true,
  "name": "Banana",
  "category": "fruit",
  "condition": "ripe",
  "condition_note": "Yellow with a few brown spots.",
  "confidence": 0.86,
  "storage": {
    "where": "counter",
    "tips": [
      "Keep away from other fruit; it speeds ripening.",
      "Freeze peeled if they get too ripe."
    ]
  },
  "shelf_life_days": {"counter": 3, "fridge": 7, "freezer": 90},
  "use_within_days": 3,
  "source": "usda+vision",
  "model": "gpt-4.1-mini",
  "cached": false,
  "something_new": {"the": "app ignores this"}
}
''';

Matcher throwsProduceError(ProduceErrorKind kind) =>
    throwsA(isA<ProduceError>().having((e) => e.kind, 'kind', kind));

void main() {
  group('parseProduceResponse', () {
    test('reads every field of a full answer', () {
      final r = parseProduceResponse(banana);
      expect(r.name, 'Banana');
      expect(r.category, 'fruit');
      expect(r.condition, ProduceCondition.ripe);
      expect(r.conditionNote, 'Yellow with a few brown spots.');
      expect(r.confidence, closeTo(0.86, 1e-9));
      expect(r.where, StorageSpot.counter);
      expect(r.tips, hasLength(2));
      expect(r.counterDays, 3);
      expect(r.fridgeDays, 7);
      expect(r.freezerDays, 90);
      expect(r.useWithinDays, 3);
      expect(r.fromUsda, isTrue);
      expect(r.model, 'gpt-4.1-mini');
      expect(r.cached, isFalse);
      expect(r.useBy(DateTime(2026, 11, 19, 15, 30)), DateTime(2026, 11, 22));
    });

    test('ok:false not_produce keeps the server message', () {
      expect(
        () => parseProduceResponse(
          '{"ok":false,"error":"not_produce","message":"That is a mug."}',
        ),
        throwsA(
          isA<ProduceError>()
              .having((e) => e.kind, 'kind', ProduceErrorKind.notProduce)
              .having((e) => e.detail, 'detail', 'That is a mug.')
              .having((e) => e.retryable, 'retryable', isFalse),
        ),
      );
    });

    test('ok:false error codes map to their kinds', () {
      ProduceErrorKind kindOf(String code) {
        try {
          parseProduceResponse('{"ok":false,"error":"$code"}');
        } on ProduceError catch (e) {
          return e.kind;
        }
        fail('no error for $code');
      }

      expect(kindOf('not_produce'), ProduceErrorKind.notProduce);
      expect(kindOf('unclear'), ProduceErrorKind.unclear);
      expect(kindOf('limit'), ProduceErrorKind.limit);
      expect(kindOf('unavailable'), ProduceErrorKind.unavailable);
      expect(kindOf('something_else'), ProduceErrorKind.unavailable);
    });

    test('an error without a message still has friendly copy', () {
      const e = ProduceError(ProduceErrorKind.unclear);
      expect(e.title, isNotEmpty);
      expect(e.detail, contains('closer'));
    });

    test('missing fields fall back to safe defaults', () {
      final r = parseProduceResponse('{"ok":true,"name":"Kale"}');
      expect(r.name, 'Kale');
      expect(r.category, 'other');
      expect(r.condition, ProduceCondition.unknown);
      expect(r.conditionNote, '');
      expect(r.confidence, isNull);
      expect(r.where, isNull);
      expect(r.tips, isEmpty);
      expect(r.fridgeDays, isNull);
      expect(r.useWithinDays, isNull);
      expect(r.bestDays, isNull);
      expect(r.useBy(DateTime(2026, 11, 19)), isNull);
      expect(r.fromUsda, isFalse);
    });

    test('odd values are cleaned up instead of crashing', () {
      final r = parseProduceResponse(
        jsonEncode({
          'ok': true,
          'name': '  Strawberries ',
          'category': 'berry',
          'condition': 'Spoiled',
          'confidence': 1.7,
          'storage': {
            'where': 'Refrigerator',
            'tips': ['a', 3, '', 'b', null, 'c', 'd', 'e'],
          },
          'shelf_life_days': {'counter': -1, 'fridge': '5', 'freezer': 'x'},
          'use_within_days': 2.4,
        }),
      );
      expect(r.name, 'Strawberries');
      expect(r.category, 'other');
      expect(r.condition, ProduceCondition.spoiling);
      expect(r.confidence, 1.0);
      expect(r.where, StorageSpot.fridge);
      expect(r.tips, ['a', 'b', 'c', 'd']);
      expect(r.counterDays, isNull);
      expect(r.fridgeDays, 5);
      expect(r.freezerDays, isNull);
      expect(r.useWithinDays, 2);
    });

    test('storage and shelf life of the wrong type are ignored', () {
      final r = parseProduceResponse(
        '{"ok":true,"name":"Leek","storage":"fridge","shelf_life_days":[1]}',
      );
      expect(r.where, isNull);
      expect(r.tips, isEmpty);
      expect(r.fridgeDays, isNull);
    });

    test('without use_within_days the recommended place is used', () {
      final r = parseProduceResponse(
        '{"ok":true,"name":"Carrot","storage":{"where":"fridge"},'
        '"shelf_life_days":{"counter":2,"fridge":21}}',
      );
      expect(r.bestDays, 21);
      expect(r.useBy(DateTime(2026, 11, 19)), DateTime(2026, 12, 10));
    });

    test('reads the whole / cut days for each place', () {
      final r = parseProduceResponse(
        '{"ok":true,"name":"Pineapple","state":"cut",'
        '"storage":{"where":"fridge"},"use_within_days":3,'
        '"use_within":{'
        '"whole":{"counter":2,"fridge":7,"freezer":360},'
        '"cut":{"counter":null,"fridge":3,"freezer":360}},'
        '"usda_spots":["fridge","freezer"],"ripen_first":true}',
      );
      expect(r.hasPlan, isTrue);
      expect(r.state, ProduceCut.cut);
      expect(r.ripenFirst, isTrue);
      expect(r.defaultSpot, StorageSpot.fridge);
      expect(r.daysFor(StorageSpot.fridge, ProduceCut.whole), 7);
      expect(r.daysFor(StorageSpot.fridge, ProduceCut.cut), 3);
      expect(r.daysFor(StorageSpot.counter, ProduceCut.cut), isNull);
      expect(r.daysFor(StorageSpot.pantry, ProduceCut.whole), 2);
      expect(r.usdaFor(StorageSpot.fridge), isTrue);
      expect(r.usdaFor(StorageSpot.counter), isFalse);
      expect(
        r.useByFor(
          DateTime(2026, 11, 19),
          StorageSpot.freezer,
          ProduceCut.whole,
        ),
        DateTime(2027, 11, 14),
      );
    });

    test('an older server without the plan still works', () {
      final r = parseProduceResponse(banana);
      expect(r.hasPlan, isFalse);
      expect(r.state, ProduceCut.whole);
      expect(r.defaultSpot, StorageSpot.counter);
      expect(r.daysFor(StorageSpot.fridge, ProduceCut.cut), 3);
      expect(r.usdaFor(StorageSpot.freezer), isTrue);
    });

    test('a plan with odd values keeps the good ones', () {
      final r = parseProduceResponse(
        '{"ok":true,"name":"Kiwi","state":"sliced",'
        '"use_within":{"whole":{"fridge":"5","counter":-1},"cut":"nope"},'
        '"usda_spots":["fridge",7,"garage"]}',
      );
      expect(r.state, ProduceCut.whole);
      expect(r.daysFor(StorageSpot.fridge, ProduceCut.whole), 5);
      expect(r.daysFor(StorageSpot.counter, ProduceCut.whole), isNull);
      expect(r.daysFor(StorageSpot.fridge, ProduceCut.cut), isNull);
      expect(r.usdaSpots, {StorageSpot.fridge});
    });

    test('use within 0 days means today', () {
      final r = parseProduceResponse(
        '{"ok":true,"name":"Avocado","use_within_days":0}',
      );
      expect(r.useBy(DateTime(2026, 11, 19, 22)), DateTime(2026, 11, 19));
    });

    test('ok:true without a name counts as unclear', () {
      expect(
        () => parseProduceResponse('{"ok":true,"name":"  "}'),
        throwsProduceError(ProduceErrorKind.unclear),
      );
    });

    test('anything that is not the produce JSON is a bad response', () {
      for (final body in [
        '<html>Bad gateway</html>',
        '[1, 2]',
        '{"success": false, "message": "Missing or wrong OCR token"}',
      ]) {
        expect(
          () => parseProduceResponse(body),
          throwsProduceError(ProduceErrorKind.badResponse),
          reason: body,
        );
      }
    });
  });

  group('photoKey', () {
    test('same bytes, same key; different bytes, different key', () {
      expect(photoKey([1, 2, 3]), photoKey([1, 2, 3]));
      expect(photoKey([1, 2, 3]), isNot(photoKey([1, 2, 4])));
      expect(photoKey(const []), '0-811c9dc5');
    });
  });

  group('ProduceReader', () {
    final endpoint = Uri.parse('https://fridge.test/produce');
    final photo = Uint8List.fromList([1, 2, 3, 4]);

    test('the default endpoint is /produce on the OCR server', () {
      expect(kProduceEndpoint.path, '/produce');
    });

    test('uploads the photo as multipart field "image"', () async {
      http.Request? sent;
      final reader = ProduceReader(
        endpoint: endpoint,
        client: MockClient((request) async {
          sent = request;
          return http.Response(banana, 200);
        }),
      );
      final r = await reader.read(photo);
      expect(r.name, 'Banana');
      expect(sent?.method, 'POST');
      expect(sent?.url, endpoint);
      expect(sent?.headers['content-type'], startsWith('multipart/form-data'));
      final body = latin1.decode(sent!.bodyBytes);
      expect(body, contains('name="image"'));
      expect(body, contains('filename="produce.jpg"'));
    });

    test('the same photo again is answered from memory', () async {
      var calls = 0;
      final reader = ProduceReader(
        endpoint: endpoint,
        client: MockClient((_) async {
          calls++;
          return http.Response(banana, 200);
        }),
      );
      expect(reader.cachedFor(photo), isNull);
      await reader.read(photo);
      await reader.read(Uint8List.fromList([1, 2, 3, 4]));
      expect(calls, 1);
      expect(reader.cachedFor(photo)?.name, 'Banana');

      await reader.read(Uint8List.fromList([9, 9]));
      expect(calls, 2);
    });

    test('a failed check is not remembered', () async {
      var calls = 0;
      final reader = ProduceReader(
        endpoint: endpoint,
        client: MockClient((_) async {
          calls++;
          return http.Response('{"ok":false,"error":"unclear"}', 200);
        }),
      );
      await expectLater(
        reader.read(photo),
        throwsProduceError(ProduceErrorKind.unclear),
      );
      await expectLater(
        reader.read(photo),
        throwsProduceError(ProduceErrorKind.unclear),
      );
      expect(calls, 2);
    });

    test('ok:false answers are never retried', () async {
      var calls = 0;
      final reader = ProduceReader(
        endpoint: endpoint,
        client: MockClient((_) async {
          calls++;
          return http.Response('{"ok":false,"error":"limit"}', 200);
        }),
      );
      await expectLater(
        reader.read(photo),
        throwsProduceError(ProduceErrorKind.limit),
      );
      expect(calls, 1);
    });

    test('a server crash is retried once, then succeeds', () async {
      var calls = 0;
      final reader = ProduceReader(
        endpoint: endpoint,
        client: MockClient((_) async {
          calls++;
          return calls == 1
              ? http.Response('<html>Bad gateway</html>', 502)
              : http.Response(banana, 200);
        }),
      );
      final r = await reader.read(photo);
      expect(r.name, 'Banana');
      expect(calls, 2);
    });

    test('retries at most once', () async {
      var calls = 0;
      final reader = ProduceReader(
        endpoint: endpoint,
        maxRetries: 5,
        client: MockClient((_) async {
          calls++;
          return http.Response('oops', 500);
        }),
      );
      await expectLater(
        reader.read(photo),
        throwsProduceError(ProduceErrorKind.badResponse),
      );
      expect(calls, 2);
    });

    test('a timeout becomes an offline error', () async {
      var calls = 0;
      final reader = ProduceReader(
        endpoint: endpoint,
        timeout: const Duration(milliseconds: 20),
        client: MockClient((_) async {
          calls++;
          await Future<void>.delayed(const Duration(milliseconds: 200));
          return http.Response(banana, 200);
        }),
      );
      await expectLater(
        reader.read(photo),
        throwsProduceError(ProduceErrorKind.offline),
      );
      expect(calls, 2);
    });

    test('no connection becomes an offline error', () async {
      final reader = ProduceReader(
        endpoint: endpoint,
        maxRetries: 0,
        client: MockClient((_) async => throw http.ClientException('down')),
      );
      await expectLater(
        reader.read(photo),
        throwsProduceError(ProduceErrorKind.offline),
      );
    });

    test('a wrong token reads as unavailable', () async {
      final reader = ProduceReader(
        endpoint: endpoint,
        client: MockClient(
          (_) async => http.Response('{"success":false}', 401),
        ),
      );
      await expectLater(
        reader.read(photo),
        throwsProduceError(ProduceErrorKind.unavailable),
      );
    });
  });
}
