import 'dart:convert';

import 'package:http/http.dart' as http;

/// Address of the OCR backend (backend/app.py). By default this is the hosted
/// server on Render, the same one the fridge's main terminal sends its
/// photos to, so the phone and the fridge read dates the same way.
/// Override to use a laptop on your own network, or a Codespace:
///   flutter run --dart-define=OCR_URL=http://172.20.10.2:5000/ocr
const kOcrEndpoint = String.fromEnvironment(
  'OCR_URL',
  defaultValue: 'https://fridge-ocr.onrender.com/ocr',
);

/// Optional shared token for a hosted OCR server (backend OCR_TOKEN):
///   flutter build web --dart-define=OCR_TOKEN=...
const kOcrToken = String.fromEnvironment('OCR_TOKEN');

Map<String, String> _tokenHeader() =>
    kOcrToken.isEmpty ? const {} : {'X-OCR-Token': kOcrToken};

/// Shown when the label only has a manufacture date (#17).
const kManufactureOnlyMessage =
    'Only a manufacture date was found. Please enter the expiration date.';

/// Result of asking the backend to read the date printed on a label.
class LabelReadResult {
  const LabelReadResult({
    this.date,
    this.message,
    this.manufactureOnly = false,
  });

  /// The expiration date, when one was found.
  final DateTime? date;

  /// What to tell the user when no date was found.
  final String? message;

  /// True when the label only showed a manufacture date, so the user has to
  /// type in the expiration date themselves.
  final bool manufactureOnly;
}

const _notResponding = LabelReadResult(
  message: 'The label reader is not responding. Enter the date instead.',
);

/// Turns the backend's JSON answer into a [LabelReadResult]. Returns null
/// when the body is not a JSON object, which means the server is not running.
/// [useServerMessage] keeps the server's own wording for a missing date.
LabelReadResult? _parseReadResult(
  String body, {
  required bool useServerMessage,
}) {
  Object? data;
  try {
    data = jsonDecode(body);
  } catch (_) {
    return null;
  }
  if (data is! Map) return null;
  if (data['success'] == true) {
    final date = DateTime.tryParse((data['date'] ?? '').toString());
    if (date != null) return LabelReadResult(date: date);
  }
  if (data['mfg_only'] == true) {
    return const LabelReadResult(
      message: kManufactureOnlyMessage,
      manufactureOnly: true,
    );
  }
  final message = useServerMessage ? data['message']?.toString() : null;
  return LabelReadResult(
    message: (message == null || message.isEmpty)
        ? 'Expiration date not found. Please enter the date.'
        : message,
  );
}

/// Wakes the hosted OCR server. Render's free plan puts it to sleep after a
/// while, and the first request after that can take up to a minute, so the
/// app calls this when it starts and again when Add Item or Scan produce
/// opens. Never throws.
Future<void> warmUpLabelReader({http.Client? client}) async {
  final owned = client == null;
  final c = client ?? http.Client();
  try {
    final health = Uri.parse(kOcrEndpoint).resolve('/health');
    await c.get(health).timeout(const Duration(seconds: 75));
  } catch (_) {
    // Nothing to do: the real request will report any problem.
  } finally {
    if (owned) c.close();
  }
}

/// Asks the OCR backend to photograph the label and read its expiration
/// date (#14). Never throws: failures come back as a [LabelReadResult]
/// with a message.
Future<LabelReadResult> readExpirationFromLabel({
  http.Client? client,
  Duration timeout = const Duration(seconds: 30),
}) async {
  final owned = client == null;
  final c = client ?? http.Client();
  try {
    final response = await c
        .post(
          Uri.parse(kOcrEndpoint),
          headers: {'Content-Type': 'application/json', ..._tokenHeader()},
        )
        .timeout(timeout);
    // The server answers 400 with JSON when it found no date.
    if (response.statusCode != 200 && response.statusCode != 400) {
      return _notResponding;
    }
    return _parseReadResult(response.body, useServerMessage: true) ??
        _notResponding;
  } catch (_) {
    return const LabelReadResult(
      message: 'Could not reach the label reader. Enter the date instead.',
    );
  } finally {
    if (owned) c.close();
  }
}

/// Sends a photo of the label, taken on the phone, to the OCR backend and
/// reads its expiration date. Never throws: failures come back as a
/// [LabelReadResult] with a message.
Future<LabelReadResult> readExpirationFromPhoto(
  List<int> jpegBytes, {
  http.Client? client,
  Duration timeout = const Duration(seconds: 120),
}) async {
  final owned = client == null;
  final c = client ?? http.Client();
  try {
    final request = http.MultipartRequest('POST', Uri.parse(kOcrEndpoint))
      ..headers.addAll(_tokenHeader())
      ..files.add(
        http.MultipartFile.fromBytes('image', jpegBytes, filename: 'label.jpg'),
      );
    final response = await http.Response.fromStream(
      await c.send(request).timeout(timeout),
    );
    // The server answers 400 with JSON when it found no date; only a
    // non-JSON answer means it is not running.
    return _parseReadResult(response.body, useServerMessage: false) ??
        _notResponding;
  } catch (_) {
    return const LabelReadResult(
      message: 'Could not reach the label reader. Enter the date instead.',
    );
  } finally {
    if (owned) c.close();
  }
}
