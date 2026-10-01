import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_fridge/services/product_lookup.dart';

void main() {
  MockClient respond(int status, String body, {List<http.Request>? seen}) =>
      MockClient((request) async {
        seen?.add(request);
        return http.Response(body, status);
      });

  test('returns the product name and first brand', () async {
    final seen = <http.Request>[];
    final product = await lookupProduct(
      '0123456789012',
      client: respond(
        200,
        '{"status":1,"product":{"product_name":"Whole Milk","brands":"Horizon, Danone"}}',
        seen: seen,
      ),
    );
    expect(product?.name, 'Whole Milk');
    expect(product?.brand, 'Horizon');
    expect(seen.single.url.path, '/api/v2/product/0123456789012.json');
    expect(seen.single.url.queryParameters['fields'], contains('image_front'));
    expect(seen.single.headers['User-Agent'], kUserAgent);
  });

  test('reads the photo, ingredients, size and categories', () async {
    final product = await lookupProduct(
      '016000275270',
      client: respond(200, '''
{"status":1,"product":{
  "product_name":"Cheerios",
  "brands":"General Mills",
  "quantity":"12 oz",
  "image_front_small_url":"https://images.openfoodfacts.org/x/front.200.jpg",
  "ingredients_text":"/ whole grain oats, sugar, salt",
  "categories_tags":["en:breakfasts","en:breakfast-cereals"]
}}'''),
    );
    expect(
      product?.imageUrl,
      'https://images.openfoodfacts.org/x/front.200.jpg',
    );
    expect(product?.ingredients, 'whole grain oats, sugar, salt');
    expect(product?.quantity, '12 oz');
    expect(product?.categories, ['en:breakfasts', 'en:breakfast-cereals']);
  });

  test('prefers the English name and ingredients when present', () async {
    final product = await lookupProduct(
      '1',
      client: respond(
        200,
        '{"status":1,"product":{"product_name":"Lait entier","product_name_en":"Whole milk","ingredients_text":"lait","ingredients_text_en":"milk"}}',
      ),
    );
    expect(product?.name, 'Whole milk');
    expect(product?.ingredients, 'milk');
  });

  test('missing optional fields come back empty, not null', () async {
    final product = await lookupProduct(
      '1',
      client: respond(200, '{"status":1,"product":{"product_name":"Eggs"}}'),
    );
    expect(product?.brand, '');
    expect(product?.imageUrl, '');
    expect(product?.ingredients, '');
    expect(product?.quantity, '');
    expect(product?.categories, isEmpty);
  });

  test('unknown product returns null', () async {
    final product = await lookupProduct(
      '000',
      client: respond(200, '{"status":0,"status_verbose":"product not found"}'),
    );
    expect(product, isNull);
  });

  test('a product with no name returns null', () async {
    final product = await lookupProduct(
      '000',
      client: respond(200, '{"status":1,"product":{"product_name":""}}'),
    );
    expect(product, isNull);
  });

  test('server errors and bad JSON return null instead of throwing', () async {
    expect(await lookupProduct('1', client: respond(500, 'oops')), isNull);
    expect(await lookupProduct('1', client: respond(404, '{}')), isNull);
    expect(await lookupProduct('1', client: respond(200, 'not json')), isNull);
  });

  test('an empty barcode does not hit the network', () async {
    final seen = <http.Request>[];
    expect(
      await lookupProduct('  ', client: respond(200, '{}', seen: seen)),
      isNull,
    );
    expect(seen, isEmpty);
  });
}
