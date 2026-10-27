import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_fridge/services/label_reader.dart';

const found = '{"success":true,"date":"2026-09-20"}';
const mfgOnly = '{"success":false,"mfg_only":true,"message":"Try again."}';
const notFound = '{"success":false,"mfg_only":false,"message":"Try again."}';

MockClient respond(int status, String body) =>
    MockClient((request) async => http.Response(body, status));

void main() {
  Future<LabelReadResult> device(int status, String body) =>
      readExpirationFromLabel(client: respond(status, body));

  Future<LabelReadResult> photo(int status, String body) =>
      readExpirationFromPhoto([1, 2, 3], client: respond(status, body));

  test('fridge camera: returns the date the server found', () async {
    final result = await device(200, found);
    expect(result.date, DateTime(2026, 9, 20));
    expect(result.manufactureOnly, isFalse);
  });

  test('fridge camera: manufacture-only label', () async {
    final result = await device(400, mfgOnly);
    expect(result.date, isNull);
    expect(result.manufactureOnly, isTrue);
    expect(result.message, kManufactureOnlyMessage);
  });

  test('fridge camera: keeps the server message when no date', () async {
    final result = await device(400, notFound);
    expect(result.date, isNull);
    expect(result.manufactureOnly, isFalse);
    expect(result.message, 'Try again.');
  });

  test('fridge camera: a server error means not responding', () async {
    final result = await device(500, 'oops');
    expect(result.date, isNull);
    expect(result.message, contains('not responding'));
  });

  test('phone photo: returns the date the server found', () async {
    final result = await photo(200, found);
    expect(result.date, DateTime(2026, 9, 20));
    expect(result.manufactureOnly, isFalse);
  });

  test('phone photo: manufacture-only label', () async {
    final result = await photo(400, mfgOnly);
    expect(result.date, isNull);
    expect(result.manufactureOnly, isTrue);
    expect(result.message, kManufactureOnlyMessage);
  });

  test('phone photo: no date uses the standard message', () async {
    final result = await photo(400, notFound);
    expect(result.date, isNull);
    expect(result.manufactureOnly, isFalse);
    expect(result.message, contains('not found'));
  });

  test('phone photo: a reply that is not JSON means not responding', () async {
    final result = await photo(502, '<html>Bad gateway</html>');
    expect(result.date, isNull);
    expect(result.message, contains('not responding'));
  });

  test('warm-up pings the server health page', () async {
    Uri? asked;
    final client = MockClient((request) async {
      asked = request.url;
      return http.Response('ok', 200);
    });
    await warmUpLabelReader(client: client);
    expect(asked?.path, '/health');
  });

  test('warm-up never throws when the server is down', () async {
    final client = MockClient((request) async => throw Exception('offline'));
    await warmUpLabelReader(client: client);
  });
}
