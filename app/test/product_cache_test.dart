import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/services/product_cache.dart';
import 'package:smart_fridge/services/product_lookup.dart';

class MemoryStore implements ProductStore {
  final data = <String, String>{};
  bool broken = false;

  @override
  Future<String?> read(String key) async {
    if (broken) throw StateError('storage unavailable');
    return data[key];
  }

  @override
  Future<void> write(String key, String value) async {
    if (broken) throw StateError('storage unavailable');
    data[key] = value;
  }
}

const milk = ProductInfo(
  name: 'Whole Milk',
  brand: 'Horizon',
  imageUrl: 'https://images.openfoodfacts.org/x/front.200.jpg',
  ingredients: 'Milk, vitamin D3',
  quantity: '1 gal',
  categories: ['en:dairies', 'en:milks'],
);

void main() {
  late MemoryStore store;
  late List<String> calls;
  var day = DateTime.utc(2026, 11, 1);

  Future<ProductInfo?> Function(String) answers(ProductInfo? product) =>
      (code) async {
        calls.add(code);
        return product;
      };

  Future<ProductInfo?> lookup(String code, {ProductInfo? online}) =>
      lookupProductCached(
        code,
        store: store,
        fetch: answers(online),
        now: () => day,
      );

  setUp(() {
    store = MemoryStore();
    calls = [];
    day = DateTime.utc(2026, 11, 1);
  });

  test('first scan asks Open Food Facts and remembers the product', () async {
    final product = await lookup('0123', online: milk);
    expect(product?.name, 'Whole Milk');
    expect(calls, ['0123']);
    expect(store.data.keys, ['product:0123']);
  });

  test('repeat scan comes from the phone with no network call', () async {
    await lookup('0123', online: milk);
    day = day.add(const Duration(days: 29));
    final again = await lookup('0123');
    expect(calls, ['0123']);
    expect(again?.name, 'Whole Milk');
    expect(again?.brand, 'Horizon');
    expect(again?.imageUrl, milk.imageUrl);
    expect(again?.ingredients, milk.ingredients);
    expect(again?.quantity, '1 gal');
    expect(again?.categories, ['en:dairies', 'en:milks']);
  });

  test('a stale copy is refreshed from Open Food Facts', () async {
    await lookup('0123', online: milk);
    day = day.add(kProductCacheTtl);
    const renamed = ProductInfo(name: 'Organic Whole Milk');
    final product = await lookup('0123', online: renamed);
    expect(calls, ['0123', '0123']);
    expect(product?.name, 'Organic Whole Milk');
    expect(await lookup('0123'), isNotNull);
    expect(calls.length, 2);
  });

  test('offline with a stale copy still returns the old name', () async {
    await lookup('0123', online: milk);
    day = day.add(const Duration(days: 90));
    final product = await lookup('0123');
    expect(calls.length, 2);
    expect(product?.name, 'Whole Milk');
  });

  test('unknown barcode is not remembered', () async {
    expect(await lookup('999'), isNull);
    expect(store.data, isEmpty);
  });

  test('blank barcode does nothing', () async {
    expect(await lookup('  ', online: milk), isNull);
    expect(calls, isEmpty);
  });

  test('a broken store falls back to the plain lookup', () async {
    store.broken = true;
    final product = await lookup('0123', online: milk);
    expect(product?.name, 'Whole Milk');
    expect(calls, ['0123']);
  });

  test('a corrupted entry is ignored', () async {
    store.data['product:0123'] = 'not json';
    final product = await lookup('0123', online: milk);
    expect(product?.name, 'Whole Milk');
    expect(store.data['product:0123'], contains('Whole Milk'));
  });
}
