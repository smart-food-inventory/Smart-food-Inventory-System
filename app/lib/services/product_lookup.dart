import 'dart:convert';

import 'package:http/http.dart' as http;

/// Identifies this app to Open Food Facts, which asks every client to send
/// one. Browsers set their own on the web build, so it is ignored there.
const kUserAgent = 'SmartFridge/1.0 (senior project, smart-food-inventory)';

/// What Open Food Facts knows about a barcode.
///
/// Everything here comes from https://world.openfoodfacts.org, a free,
/// volunteer-built product database (ODbL licence, credited in the UI).
/// A field is empty when the database has no value for it, which is common
/// for photos and ingredients on less popular products.
class ProductInfo {
  const ProductInfo({
    required this.name,
    this.brand = '',
    this.imageUrl = '',
    this.ingredients = '',
    this.quantity = '',
    this.categories = const [],
  });

  final String name;
  final String brand;

  /// Front-of-pack photo hosted by Open Food Facts, or empty.
  final String imageUrl;

  /// Ingredients as printed on the label, or empty.
  final String ingredients;

  /// Package size as printed, e.g. "1 L" or "12 oz", or empty.
  final String quantity;

  /// Open Food Facts category tags, broadest first,
  /// e.g. ["en:breakfasts", "en:breakfast-cereals"]. For shelf-life hints.
  final List<String> categories;
}

/// Fields we ask for. Naming them keeps the response small.
const _fields =
    'product_name,product_name_en,brands,'
    'image_front_small_url,image_front_url,'
    'ingredients_text,ingredients_text_en,'
    'quantity,categories_tags';

/// Looks a barcode up on Open Food Facts.
///
/// Returns null when the product is unknown, the response is malformed, or
/// the network fails, so the caller can show the README message
/// "Barcode not recognized. Please enter the item name." (#15).
/// Pass [client] in tests.
Future<ProductInfo?> lookupProduct(
  String barcode, {
  http.Client? client,
  Duration timeout = const Duration(seconds: 6),
}) async {
  final code = barcode.trim();
  if (code.isEmpty) return null;

  final owned = client == null;
  final c = client ?? http.Client();
  try {
    final response = await c
        .get(
          Uri.parse(
            'https://world.openfoodfacts.org/api/v2/product/$code.json'
            '?fields=$_fields',
          ),
          headers: {'User-Agent': kUserAgent},
        )
        .timeout(timeout);
    if (response.statusCode != 200) return null;

    final data = jsonDecode(response.body);
    if (data is! Map || data['status'] != 1) return null;
    final product = data['product'];
    if (product is! Map) return null;

    String text(String field) => (product[field] ?? '').toString().trim();
    String firstOf(List<String> fields) {
      for (final field in fields) {
        final value = text(field);
        if (value.isNotEmpty) return value;
      }
      return '';
    }

    final name = firstOf(['product_name_en', 'product_name']);
    if (name.isEmpty) return null;

    final categories = product['categories_tags'];
    return ProductInfo(
      name: name,
      brand: text('brands').split(',').first.trim(),
      imageUrl: firstOf(['image_front_small_url', 'image_front_url']),
      // Volunteer-entered text sometimes starts with stray punctuation.
      ingredients: firstOf(['ingredients_text_en', 'ingredients_text'])
          .replaceFirst(RegExp(r'^[\s/,.;:-]+'), ''),
      quantity: text('quantity'),
      categories: categories is List
          ? categories.map((tag) => tag.toString()).toList()
          : const [],
    );
  } catch (_) {
    return null;
  } finally {
    if (owned) c.close();
  }
}
