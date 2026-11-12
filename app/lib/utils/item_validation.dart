/// Validation for the Add-Item-Screen form.
///
/// Free of Flutter and Firebase imports so it can be unit tested directly.
/// Each message is the exact string from the README sad paths.
library;

const kEnterItemName = 'Please enter an item name';
const kSelectExpirationDate = 'Please select an expiration date';
const kDateInPast = 'Expiration date cannot be in the past';
const kBarcodeNotRecognized =
    'Barcode not recognized. Please enter the item name.';

/// Shown when the scanner closes without reading a barcode (DT-1 R5/R6).
const kNoBarcodeScanned =
    'No barcode scanned. Type the number above, or enter the item name.';

/// Returns the first problem with the form, or null when it can be saved.
///
/// Today counts as valid: food that expires today is still in date.
/// Pass [now] to make tests deterministic.
String? validateNewItem({
  required String name,
  required DateTime? expiration,
  DateTime? now,
}) {
  if (name.trim().isEmpty) return kEnterItemName;
  if (expiration == null) return kSelectExpirationDate;

  final today = now ?? DateTime.now();
  final midnightToday = DateTime(today.year, today.month, today.day);
  final midnightExpiry = DateTime(
    expiration.year,
    expiration.month,
    expiration.day,
  );
  if (midnightExpiry.isBefore(midnightToday)) return kDateInPast;

  return null;
}

/// `YYYY-MM-DD`, the format each item's `expiration` is stored in.
String isoDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

/// `MM/DD/YYYY`, how dates are shown in the form (matches the README).
String displayDate(DateTime date) =>
    '${date.month.toString().padLeft(2, '0')}/'
    '${date.day.toString().padLeft(2, '0')}/'
    '${date.year}';
