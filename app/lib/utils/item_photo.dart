import 'dart:convert';
import 'dart:typed_data';

/// Leftovers photos are stored inside the item row itself, as a small
/// data URI in the `image` field, so no storage bucket is needed.
///
/// The phone shrinks the photo to this long side before we see it.
const kItemPhotoMaxSide = 320.0;

/// JPEG quality used when picking (0-100).
const kItemPhotoQuality = 70;

/// A photo bigger than this is refused, so a row stays small in the
/// database and in the offline cache.
const kItemPhotoMaxBytes = 40 * 1024;

/// "image/jpeg", "image/png" or "image/webp" from the first bytes, or null
/// when [bytes] is none of those. The photo library can hand back a PNG
/// even though we ask for JPEG, so we don't just assume.
String? imageMime(Uint8List bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF) {
    return 'image/jpeg';
  }
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47) {
    return 'image/png';
  }
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return 'image/webp';
  }
  return null;
}

/// True when [bytes] is a picture we know and small enough to store.
bool photoFitsLimit(Uint8List bytes) =>
    bytes.isNotEmpty &&
    bytes.length <= kItemPhotoMaxBytes &&
    imageMime(bytes) != null;

/// `data:image/jpeg;base64,...` for [bytes]. Throws [ArgumentError] when
/// the bytes are not a known picture type.
String photoDataUri(Uint8List bytes) {
  final mime = imageMime(bytes);
  if (mime == null) throw ArgumentError('Not a JPEG, PNG or WebP image');
  return 'data:$mime;base64,${base64Encode(bytes)}';
}

bool isDataUri(String value) => value.startsWith('data:image/');

/// The picture bytes inside a data URI, or null when [value] is not one
/// (a web address, empty) or its base64 is broken.
Uint8List? bytesFromDataUri(String value) {
  if (!isDataUri(value)) return null;
  final comma = value.indexOf(',');
  if (comma < 0) return null;
  try {
    return base64Decode(value.substring(comma + 1));
  } on FormatException {
    return null;
  }
}
