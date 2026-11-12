import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'product_lookup.dart';

/// Where cached products are kept. The app uses the phone's own storage
/// ([PhoneProductStore]); tests pass an in-memory one.
abstract class ProductStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

/// Keeps products in the phone's storage (shared_preferences), so they
/// survive restarts and are there with no signal.
class PhoneProductStore implements ProductStore {
  Future<SharedPreferences>? _prefs;
  Future<SharedPreferences> get _instance =>
      _prefs ??= SharedPreferences.getInstance();

  @override
  Future<String?> read(String key) async => (await _instance).getString(key);

  @override
  Future<void> write(String key, String value) async {
    await (await _instance).setString(key, value);
  }
}

/// How long a remembered product counts as fresh. Names and brands rarely
/// change, so a month keeps repeat scans instant without going stale.
const kProductCacheTtl = Duration(days: 30);

const _prefix = 'product:';

/// FR-04: looks a barcode up, remembering the answer on the phone.
///
/// - A product seen in the last [ttl] comes straight from storage, with no
///   network call, so repeat scans are instant and work offline.
/// - Otherwise it asks Open Food Facts through [fetch] and remembers a hit.
/// - If Open Food Facts can't be reached (or no longer knows the barcode)
///   but an older copy is stored, that copy is returned instead of nothing.
///
/// A broken store never blocks a scan: read and write errors fall back to
/// the plain lookup.
Future<ProductInfo?> lookupProductCached(
  String barcode, {
  ProductStore? store,
  Future<ProductInfo?> Function(String barcode) fetch = lookupProduct,
  DateTime Function() now = DateTime.now,
  Duration ttl = kProductCacheTtl,
}) async {
  final code = barcode.trim();
  if (code.isEmpty) return null;
  final s = store ?? _defaultStore;

  _Cached? cached;
  try {
    cached = _Cached.decode(await s.read('$_prefix$code'));
  } catch (_) {
    cached = null;
  }
  if (cached != null && now().difference(cached.savedAt) < ttl) {
    return cached.product;
  }

  final fresh = await fetch(code);
  if (fresh == null) return cached?.product;

  try {
    await s.write('$_prefix$code', _Cached(fresh, now()).encode());
  } catch (_) {
    // Not being able to remember it is fine; the scan still works.
  }
  return fresh;
}

final ProductStore _defaultStore = PhoneProductStore();

class _Cached {
  const _Cached(this.product, this.savedAt);

  final ProductInfo product;
  final DateTime savedAt;

  String encode() => jsonEncode({
    'name': product.name,
    'brand': product.brand,
    'imageUrl': product.imageUrl,
    'ingredients': product.ingredients,
    'quantity': product.quantity,
    'categories': product.categories,
    'savedAt': savedAt.toUtc().toIso8601String(),
  });

  static _Cached? decode(String? raw) {
    if (raw == null) return null;
    final data = jsonDecode(raw);
    if (data is! Map) return null;
    final name = (data['name'] ?? '').toString();
    final savedAt = DateTime.tryParse((data['savedAt'] ?? '').toString());
    if (name.isEmpty || savedAt == null) return null;
    String text(String key) => (data[key] ?? '').toString();
    final categories = data['categories'];
    return _Cached(
      ProductInfo(
        name: name,
        brand: text('brand'),
        imageUrl: text('imageUrl'),
        ingredients: text('ingredients'),
        quantity: text('quantity'),
        categories: categories is List
            ? categories.map((c) => c.toString()).toList()
            : const [],
      ),
      savedAt,
    );
  }
}
