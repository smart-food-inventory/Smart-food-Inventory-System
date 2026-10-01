import 'dart:convert';

import 'package:http/http.dart' as http;

/// Address of the laptop OCR backend (backend/app.py). Same value the old
/// Add Item screen used; it moves to config once the ESP32 has a fixed
/// address (see the EE meeting questions).
const kOcrEndpoint = 'http://172.20.10.2:5000/ocr';

/// Result of asking the backend to read the date printed on a label.
class LabelReadResult {
  const LabelReadResult({this.date, this.message});

  /// The expiration date, when one was found.
  final DateTime? date;

  /// What to tell the user when no date was found.
  final String? message;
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
          headers: {'Content-Type': 'application/json'},
        )
        .timeout(timeout);
    if (response.statusCode != 200) {
      return const LabelReadResult(
        message: 'The label reader is not responding. Enter the date instead.',
      );
    }
    final data = jsonDecode(response.body);
    if (data is Map && data['success'] == true) {
      final date = DateTime.tryParse((data['date'] ?? '').toString());
      if (date != null) return LabelReadResult(date: date);
    }
    final message = data is Map ? data['message']?.toString() : null;
    return LabelReadResult(
      message: (message == null || message.isEmpty)
          ? 'Expiration date not found. Please enter the date.'
          : message,
    );
  } catch (_) {
    return const LabelReadResult(
      message: 'Could not reach the label reader. Enter the date instead.',
    );
  } finally {
    if (owned) c.close();
  }
}
