import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/screens/add_item_screen.dart';
import 'package:smart_fridge/utils/inventory.dart';
import 'package:smart_fridge/utils/item_photo.dart';
import 'package:smart_fridge/widgets/source_image.dart';

/// A real 1x1 PNG.
final png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);

Uint8List jpegOfSize(int size) {
  final bytes = Uint8List(size);
  bytes[0] = 0xFF;
  bytes[1] = 0xD8;
  bytes[2] = 0xFF;
  return bytes;
}

void main() {
  group('thumbnail helper', () {
    test('the limits are the ones in the plan', () {
      expect(kItemPhotoMaxSide, 320);
      expect(kItemPhotoQuality, 70);
      expect(kItemPhotoMaxBytes, 40 * 1024);
    });

    test('finds the picture type from the first bytes', () {
      expect(imageMime(jpegOfSize(10)), 'image/jpeg');
      expect(imageMime(png), 'image/png');
      expect(imageMime(Uint8List.fromList([1, 2, 3])), isNull);
      expect(imageMime(Uint8List(0)), isNull);
    });

    test('a data URI round-trips', () {
      final jpeg = jpegOfSize(100);
      final uri = photoDataUri(jpeg);
      expect(uri, startsWith('data:image/jpeg;base64,'));
      expect(isDataUri(uri), isTrue);
      expect(bytesFromDataUri(uri), jpeg);
    });

    test('a PNG from the photo library keeps its own type', () {
      expect(photoDataUri(png), startsWith('data:image/png;base64,'));
    });

    test('something that is not a picture is refused', () {
      expect(
        () => photoDataUri(Uint8List.fromList([1, 2, 3])),
        throwsArgumentError,
      );
    });

    test('web addresses and broken data give no bytes', () {
      expect(isDataUri('https://example.com/a.jpg'), isFalse);
      expect(bytesFromDataUri('https://example.com/a.jpg'), isNull);
      expect(bytesFromDataUri(''), isNull);
      expect(bytesFromDataUri('data:image/jpeg;base64'), isNull);
      expect(bytesFromDataUri('data:image/jpeg;base64,***'), isNull);
    });

    test('40 KB is the largest photo that fits', () {
      expect(photoFitsLimit(jpegOfSize(kItemPhotoMaxBytes)), isTrue);
      expect(photoFitsLimit(jpegOfSize(kItemPhotoMaxBytes + 1)), isFalse);
      expect(photoFitsLimit(Uint8List(0)), isFalse);
    });
  });

  group('leftovers item map', () {
    final cooked = DateTime(2026, 9, 10);

    test('use-by is cooked plus 4 days, across a month end', () {
      expect(leftoversUseBy(cooked), DateTime(2026, 9, 14));
      expect(leftoversUseBy(DateTime(2026, 9, 28)), DateTime(2026, 10, 2));
    });

    test('has the usual fields, the photo and the cooked date', () {
      final map = leftoversItemMap(
        name: 'Pizza',
        fullness: '🌕 Full',
        expiration: leftoversUseBy(cooked),
        cooked: cooked,
        image: 'data:image/jpeg;base64,AAAA',
      );
      expect(map, {
        'name': 'Pizza',
        'fullness': '🌕 Full',
        'expiration': '2026-09-14',
        'type': 'leftovers',
        'barcode': '',
        'image': 'data:image/jpeg;base64,AAAA',
        'cooked': '2026-09-10',
      });
    });

    test('no photo means no image field', () {
      final map = leftoversItemMap(
        name: 'Rice',
        fullness: '🌕 Full',
        expiration: null,
        cooked: cooked,
      );
      expect(map.containsKey('image'), isFalse);
      expect(map['expiration'], '');
    });

    test('other item types are saved as before', () {
      final map = newItemMap(
        name: 'Apples',
        fullness: '🌕 Full',
        expiration: cooked,
        type: 'produce',
      );
      expect(map.containsKey('image'), isFalse);
      expect(map.containsKey('cooked'), isFalse);
    });
  });

  test('InventoryItem reads the image field', () {
    final item = InventoryItem.fromMap('k', {
      'name': 'Pizza',
      'image': 'data:image/png;base64,AAAA',
    });
    expect(item.image, 'data:image/png;base64,AAAA');
    expect(InventoryItem.fromMap('k', {'name': 'Milk'}).image, '');
  });

  group('SourceImage', () {
    Future<Image> show(WidgetTester tester, String src) async {
      await tester.pumpWidget(
        MaterialApp(
          home: SourceImage(
            src: src,
            width: 40,
            height: 40,
            placeholder: const SizedBox(key: Key('placeholder')),
          ),
        ),
      );
      return tester.widget<Image>(find.byType(Image));
    }

    testWidgets('a data URI uses Image.memory', (tester) async {
      final image = await show(tester, photoDataUri(png));
      expect(image.image, isA<MemoryImage>());
    });

    testWidgets('a web address uses Image.network', (tester) async {
      final image = await show(tester, 'https://example.com/a.jpg');
      expect(image.image, isA<NetworkImage>());
    });

    testWidgets('a broken data URI shows the placeholder', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: SourceImage(
            src: 'data:image/jpeg;base64,***',
            width: 40,
            height: 40,
            placeholder: SizedBox(key: Key('placeholder')),
          ),
        ),
      );
      expect(find.byType(Image), findsNothing);
      expect(find.byKey(const Key('placeholder')), findsOneWidget);
    });
  });
}
