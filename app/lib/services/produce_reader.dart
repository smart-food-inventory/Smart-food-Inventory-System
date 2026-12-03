import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'label_reader.dart' show kOcrEndpoint, kOcrToken;

/// Optional full address of the produce endpoint. By default it lives on the
/// same server as the label reader (backend/app.py, POST /produce):
///   flutter run --dart-define=PRODUCE_URL=http://172.20.10.2:5000/produce
const _kProduceUrl = String.fromEnvironment('PRODUCE_URL');

Uri get kProduceEndpoint => _kProduceUrl.isNotEmpty
    ? Uri.parse(_kProduceUrl)
    : Uri.parse(kOcrEndpoint).resolve('/produce');

/// Longest side, in pixels, of the photo the app uploads. The server sends
/// the model a 512 px photo, so anything bigger only costs upload time on a
/// phone connection.
const kProducePhotoMaxSide = 512.0;

/// What the photo shows about the food. A photo can show browning or mold,
/// but it can never prove that food is safe.
enum ProduceCondition {
  fresh('Looks fresh'),
  ripe('Ripe'),
  overripe('Overripe'),
  spoiling('Signs of spoilage'),
  unknown('Hard to tell');

  const ProduceCondition(this.label);
  final String label;

  static ProduceCondition parse(Object? value) {
    final text = (value ?? '').toString().trim().toLowerCase();
    return switch (text) {
      'fresh' => fresh,
      'ripe' => ripe,
      'overripe' || 'over-ripe' || 'over ripe' => overripe,
      'spoiling' || 'spoiled' || 'rotten' || 'moldy' => spoiling,
      _ => unknown,
    };
  }
}

/// Where the server says the food keeps best.
enum StorageSpot {
  counter('Counter'),
  pantry('Pantry'),
  fridge('Fridge'),
  freezer('Freezer');

  const StorageSpot(this.label);
  final String label;

  static StorageSpot? parse(Object? value) {
    final text = (value ?? '').toString().trim().toLowerCase();
    for (final spot in values) {
      if (spot.name == text) return spot;
    }
    if (text == 'refrigerator') return fridge;
    return null;
  }
}

/// Whole, or sliced / peeled / cut open. Cut produce keeps a lot less long.
enum ProduceCut {
  whole('Whole'),
  cut('Cut');

  const ProduceCut(this.label);
  final String label;

  static ProduceCut parse(Object? value) =>
      (value ?? '').toString().trim().toLowerCase() == 'cut' ? cut : whole;
}

/// The three places the scanner gives days for. Pantry counts as counter.
const kProduceSpots = [
  StorageSpot.counter,
  StorageSpot.fridge,
  StorageSpot.freezer,
];

/// What the server could tell from one photo of fruit or vegetables.
class ProduceResult {
  const ProduceResult({
    required this.name,
    this.category = 'other',
    this.condition = ProduceCondition.unknown,
    this.conditionNote = '',
    this.confidence,
    this.where,
    this.tips = const [],
    this.counterDays,
    this.pantryDays,
    this.fridgeDays,
    this.freezerDays,
    this.useWithinDays,
    this.state = ProduceCut.whole,
    this.useWithin = const {},
    this.usdaSpots = const {},
    this.ripenFirst = false,
    this.source = 'vision',
    this.model = '',
    this.cached = false,
  });

  final String name;

  final String category;
  final ProduceCondition condition;
  final String conditionNote;

  /// 0 to 1, or null when the server did not say.
  final double? confidence;
  final StorageSpot? where;
  final List<String> tips;
  final int? counterDays;
  final int? pantryDays;
  final int? fridgeDays;
  final int? freezerDays;

  /// The server's best guess for this item, given how it looks today.
  final int? useWithinDays;

  /// Whether the photo showed it whole or cut.
  final ProduceCut state;

  /// Days to use it in for whole and cut, in each place, already adjusted
  /// for how it looks. Empty from an older server.
  final Map<ProduceCut, Map<StorageSpot, int?>> useWithin;

  /// Places whose days come from USDA FoodKeeper rather than the model.
  final Set<StorageSpot> usdaSpots;

  /// USDA says to ripen it on the counter first; fridge times start at ripe.
  final bool ripenFirst;

  /// "usda+vision" when the USDA FoodKeeper had a match, else "vision".
  final String source;
  final String model;
  final bool cached;

  bool get fromUsda => source == 'usda+vision';

  /// True when the server sent days for whole / cut and each place, so the
  /// app can offer the switches.
  bool get hasPlan => useWithin.isNotEmpty;

  /// Where it should go by default: the server's pick, pantry as counter.
  StorageSpot get defaultSpot => switch (where) {
    StorageSpot.pantry || StorageSpot.counter => StorageSpot.counter,
    StorageSpot.freezer => StorageSpot.freezer,
    _ => StorageSpot.fridge,
  };

  /// Days to use it in when kept at [spot], whole or [cut]. Falls back to
  /// [bestDays] when the server didn't send the full plan.
  int? daysFor(StorageSpot spot, ProduceCut cut) {
    if (!hasPlan) return bestDays;
    final place = spot == StorageSpot.pantry ? StorageSpot.counter : spot;
    return useWithin[cut]?[place];
  }

  /// Whether the days for [spot] come from USDA.
  bool usdaFor(StorageSpot spot) => hasPlan
      ? usdaSpots.contains(
          spot == StorageSpot.pantry ? StorageSpot.counter : spot,
        )
      : fromUsda;

  /// The date to use it by when kept at [spot], whole or [cut].
  DateTime? useByFor(DateTime today, StorageSpot spot, ProduceCut cut) {
    final days = daysFor(spot, cut);
    if (days == null) return null;
    return DateTime(today.year, today.month, today.day + days);
  }

  int? daysIn(StorageSpot spot) => switch (spot) {
    StorageSpot.counter => counterDays,
    StorageSpot.pantry => pantryDays ?? counterDays,
    StorageSpot.fridge => fridgeDays,
    StorageSpot.freezer => freezerDays,
  };

  /// Days to use it in: the server's estimate, or failing that the shelf
  /// life where it should be kept.
  int? get bestDays {
    if (useWithinDays != null) return useWithinDays;
    final spot = where;
    if (spot != null && daysIn(spot) != null) return daysIn(spot);
    return fridgeDays;
  }

  /// The date to use it by, counted from [today]. Null when unknown.
  DateTime? useBy(DateTime today) {
    final days = bestDays;
    if (days == null) return null;
    return DateTime(today.year, today.month, today.day + days);
  }
}

/// Why the produce check gave no answer.
enum ProduceErrorKind {
  notProduce,

  /// Too dark, blurry or far away to tell.
  unclear,

  /// The server's daily budget for photo checks is used up.
  limit,

  /// The server has the feature turned off or the model is down.
  unavailable,

  /// No answer: no connection, or the request timed out.
  offline,

  /// An answer we could not read (server crash, proxy page...).
  badResponse,
}

/// A failed produce check, with copy that can go straight on screen.
class ProduceError implements Exception {
  const ProduceError(this.kind, [this.serverMessage = '']);

  final ProduceErrorKind kind;

  /// The server's own explanation, when it sent one.
  final String serverMessage;

  /// Worth one automatic retry: the request never got a real answer.
  bool get retryable =>
      kind == ProduceErrorKind.offline || kind == ProduceErrorKind.badResponse;

  String get title => switch (kind) {
    ProduceErrorKind.notProduce => "That doesn't look like produce",
    ProduceErrorKind.unclear => "We couldn't get a clear look",
    ProduceErrorKind.limit => 'Photo checks are paused for today',
    ProduceErrorKind.unavailable => 'Produce check is unavailable',
    ProduceErrorKind.offline => "Couldn't reach the server",
    ProduceErrorKind.badResponse => 'Something went wrong',
  };

  String get detail {
    final own = serverMessage.trim();
    final useOwn =
        own.isNotEmpty &&
        own.length <= 200 &&
        (kind == ProduceErrorKind.notProduce ||
            kind == ProduceErrorKind.unclear ||
            kind == ProduceErrorKind.limit);
    if (useOwn) return own;
    return switch (kind) {
      ProduceErrorKind.notProduce =>
        'Try a close photo of one fruit or vegetable.',
      ProduceErrorKind.unclear =>
        'Move closer, fill the frame with the food and avoid glare or dark '
            'shadows.',
      ProduceErrorKind.limit =>
        'The daily limit for photo checks was reached. You can still add it '
            'by hand.',
      ProduceErrorKind.unavailable =>
        'The service is not available right now. Try again later, or add it '
            'by hand.',
      ProduceErrorKind.offline =>
        'Check your connection and try again. The server can take up to a '
            'minute to wake up.',
      ProduceErrorKind.badResponse =>
        'The server sent an answer we could not read. Please try again.',
    };
  }

  @override
  String toString() => 'ProduceError(${kind.name}: $serverMessage)';
}

ProduceErrorKind _errorKind(Object? code) {
  return switch ((code ?? '').toString().trim().toLowerCase()) {
    'not_produce' => ProduceErrorKind.notProduce,
    'unclear' => ProduceErrorKind.unclear,
    'limit' => ProduceErrorKind.limit,
    _ => ProduceErrorKind.unavailable,
  };
}

/// Whole days from a JSON value: ints, doubles or numeric strings. Anything
/// negative, absurd or not a number is null.
int? _days(Object? value) {
  num? n;
  if (value is num) {
    n = value;
  } else if (value is String) {
    n = num.tryParse(value.trim());
  }
  if (n == null || n.isNaN || n.isInfinite || n < 0 || n > 3650) return null;
  return n.round();
}

String _text(Object? value) => value is String ? value.trim() : '';

/// Turns the body of a POST /produce answer into a [ProduceResult].
///
/// Throws [ProduceError] for `ok: false` and for anything that is not the
/// expected JSON object. Missing or odd fields fall back to safe defaults
/// and unknown fields are ignored.
ProduceResult parseProduceResponse(String body) {
  Object? data;
  try {
    data = jsonDecode(body);
  } catch (_) {
    throw const ProduceError(ProduceErrorKind.badResponse);
  }
  if (data is! Map) throw const ProduceError(ProduceErrorKind.badResponse);

  if (data['ok'] != true) {
    // A reply without "ok" at all is not from the produce endpoint.
    if (!data.containsKey('ok') && !data.containsKey('error')) {
      throw ProduceError(ProduceErrorKind.badResponse, _text(data['message']));
    }
    throw ProduceError(_errorKind(data['error']), _text(data['message']));
  }

  final name = _text(data['name']);
  if (name.isEmpty) throw const ProduceError(ProduceErrorKind.unclear);

  const categories = {'fruit', 'vegetable', 'herb', 'other'};
  final category = _text(data['category']).toLowerCase();

  final rawConfidence = data['confidence'];
  final confidence = rawConfidence is num && !rawConfidence.isNaN
      ? rawConfidence.toDouble().clamp(0.0, 1.0)
      : null;

  final storage = data['storage'];
  final storageMap = storage is Map ? storage : const {};
  final rawTips = storageMap['tips'];
  final tips = <String>[
    if (rawTips is List)
      for (final t in rawTips)
        if (t is String && t.trim().isNotEmpty) t.trim(),
  ];

  final shelf = data['shelf_life_days'];
  final shelfMap = shelf is Map ? shelf : const {};

  final plan = <ProduceCut, Map<StorageSpot, int?>>{};
  final rawPlan = data['use_within'];
  if (rawPlan is Map) {
    for (final cut in ProduceCut.values) {
      final byPlace = rawPlan[cut.name];
      if (byPlace is! Map) continue;
      plan[cut] = {
        for (final spot in kProduceSpots) spot: _days(byPlace[spot.name]),
      };
    }
  }
  final rawUsda = data['usda_spots'];
  final usdaSpots = <StorageSpot>{
    if (rawUsda is List)
      for (final s in rawUsda)
        if (StorageSpot.parse(s) case final spot?) spot,
  };

  return ProduceResult(
    name: name,
    category: categories.contains(category) ? category : 'other',
    condition: ProduceCondition.parse(data['condition']),
    conditionNote: _text(data['condition_note']),
    confidence: confidence,
    where: StorageSpot.parse(storageMap['where']),
    tips: tips.take(4).toList(),
    counterDays: _days(shelfMap['counter']),
    pantryDays: _days(shelfMap['pantry']),
    fridgeDays: _days(shelfMap['fridge']),
    freezerDays: _days(shelfMap['freezer']),
    useWithinDays: _days(data['use_within_days']),
    state: ProduceCut.parse(data['state']),
    useWithin: plan,
    usdaSpots: usdaSpots,
    ripenFirst: data['ripen_first'] == true,
    source: _text(data['source']).isEmpty ? 'vision' : _text(data['source']),
    model: _text(data['model']),
    cached: data['cached'] == true,
  );
}

/// A short fingerprint of the photo bytes, so the same photo sent twice is
/// answered from memory. Plain 32-bit FNV-1a, written so it gives the same
/// answer on the web (no 64-bit ints there).
String photoKey(List<int> bytes) {
  var h = 0x811c9dc5;
  for (final b in bytes) {
    h = (h ^ (b & 0xff)) & 0xffffffff;
    // h * 16777619 == (h << 24) + h * 403, kept under 2^53.
    h = (((h << 24) & 0xffffffff) + h * 403) & 0xffffffff;
  }
  return '${bytes.length}-${h.toRadixString(16)}';
}

/// Sends produce photos to the server and remembers recent answers.
class ProduceReader {
  ProduceReader({
    http.Client? client,
    Uri? endpoint,
    this.timeout = const Duration(seconds: 75),
    this.maxRetries = 1,
    this.cacheSize = 8,
  }) : _client = client,
       _endpoint = endpoint;

  final http.Client? _client;
  final Uri? _endpoint;

  /// Per attempt. The first request after Render puts the server to sleep
  /// can take most of a minute.
  final Duration timeout;

  /// Automatic retries when there was no real answer. Never more than one,
  /// so a flaky connection doesn't burn photo-check credits.
  final int maxRetries;
  final int cacheSize;

  final _recent = <String, ProduceResult>{};

  /// The answer for this exact photo if it was checked before, else null.
  ProduceResult? cachedFor(List<int> photo) => _recent[photoKey(photo)];

  /// Asks the server what the produce in [photo] is. Throws [ProduceError].
  Future<ProduceResult> read(Uint8List photo) async {
    final key = photoKey(photo);
    final known = _recent[key];
    if (known != null) return known;

    final owned = _client == null;
    final client = _client ?? http.Client();
    try {
      final retries = maxRetries.clamp(0, 1);
      for (var attempt = 0; ; attempt++) {
        try {
          final result = await _send(client, photo);
          _remember(key, result);
          return result;
        } on ProduceError catch (e) {
          if (!e.retryable || attempt >= retries) rethrow;
        }
      }
    } finally {
      if (owned) client.close();
    }
  }

  void _remember(String key, ProduceResult result) {
    _recent.remove(key);
    _recent[key] = result;
    while (_recent.length > cacheSize) {
      _recent.remove(_recent.keys.first);
    }
  }

  Future<ProduceResult> _send(http.Client client, Uint8List photo) async {
    final http.Response response;
    try {
      final url = _endpoint ?? kProduceEndpoint;
      final request = http.MultipartRequest('POST', url)
        ..headers.addAll(
          kOcrToken.isEmpty ? const {} : {'X-OCR-Token': kOcrToken},
        )
        ..files.add(
          http.MultipartFile.fromBytes('image', photo, filename: 'produce.jpg'),
        );
      final streamed = await client.send(request).timeout(timeout);
      response = await http.Response.fromStream(streamed).timeout(timeout);
    } on TimeoutException {
      throw const ProduceError(ProduceErrorKind.offline);
    } catch (_) {
      throw const ProduceError(ProduceErrorKind.offline);
    }

    final status = response.statusCode;
    // Wrong token, or a server that has no /produce yet.
    if (status == 401 || status == 403 || status == 404) {
      throw const ProduceError(ProduceErrorKind.unavailable);
    }
    if (status == 413) {
      throw const ProduceError(
        ProduceErrorKind.unclear,
        'That photo is too large. Please take it again.',
      );
    }
    if (status == 429) throw const ProduceError(ProduceErrorKind.limit);
    if (status >= 500) {
      // A real crash, or Render still waking up. Use the JSON if there is
      // any, otherwise this is worth the one retry.
      try {
        return parseProduceResponse(response.body);
      } on ProduceError catch (e) {
        if (e.kind == ProduceErrorKind.unavailable ||
            e.kind == ProduceErrorKind.badResponse) {
          throw ProduceError(ProduceErrorKind.badResponse, e.serverMessage);
        }
        rethrow;
      }
    }
    return parseProduceResponse(response.body);
  }
}

/// Shared reader, so its memory of recent photos lasts between scans.
final defaultProduceReader = ProduceReader();
