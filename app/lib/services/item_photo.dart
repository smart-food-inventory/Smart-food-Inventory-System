import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';

import '../utils/item_photo.dart';

/// Gets a small photo from the camera or the photo library. Null when the
/// user backs out.
typedef PickItemPhoto = Future<Uint8List?> Function(ImageSource source);

/// The picker shrinks the photo on the phone: long side at most
/// [kItemPhotoMaxSide], JPEG at [kItemPhotoQuality].
Future<Uint8List?> pickItemPhoto(ImageSource source) async {
  final file = await ImagePicker().pickImage(
    source: source,
    maxWidth: kItemPhotoMaxSide,
    maxHeight: kItemPhotoMaxSide,
    imageQuality: kItemPhotoQuality,
    // Skips the photo-library permission prompt on iOS.
    requestFullMetadata: false,
  );
  if (file == null) return null;
  return file.readAsBytes();
}

/// Phones and the web can take a photo; desktop builds can only pick one.
bool get itemPhotoCameraAvailable =>
    kIsWeb ||
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS;
