import 'dart:async';
import 'dart:typed_data';

import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../services/item_photo.dart';
import '../services/label_reader.dart';
import '../services/product_cache.dart';
import '../services/product_lookup.dart';
import '../services/offline_sync.dart';
import '../services/user_db.dart';
import '../theme/freshtrack.dart';
import '../utils/item_photo.dart';
import '../utils/item_validation.dart';
import '../widgets/freshtrack_chrome.dart';
import '../widgets/fullness_picker.dart';
import '../widgets/source_image.dart';
import 'date_camera_screen.dart';
import 'produce_scan_screen.dart';
import 'scan_screen.dart';

typedef SaveItem = Future<void> Function(Map<String, Object?> item);
typedef ScanBarcode = Future<String?> Function(BuildContext context);
typedef LookupProduct = Future<ProductInfo?> Function(String barcode);
typedef ReadLabel = Future<LabelReadResult> Function();

/// Opens the produce photo scanner. Returns the name it added, or null.
typedef ScanProduce = Future<String?> Function(BuildContext context);

/// The fields saved for a new fridge item. The Add screen and the produce
/// scanner both build items here so they always match.
Map<String, Object?> newItemMap({
  required String name,
  required String fullness,
  required DateTime? expiration,
  required String type,
  String barcode = '',
  String image = '',
}) {
  return <String, Object?>{
    'name': name,
    'fullness': fullness,
    'expiration': expiration == null ? '' : isoDate(expiration),
    'type': type,
    'barcode': barcode,
    // Only leftovers have a photo; other items keep the same fields as before.
    if (image.isNotEmpty) 'image': image,
  };
}

/// USDA: cooked leftovers keep 3 to 4 days in the fridge. The use-by date
/// starts at the later end, so it is cooked date + 4 days.
const kLeftoversFridgeDays = 4;
const kLeftoversNote = 'USDA: 3–4 days in the fridge';

/// Default use-by date for leftovers cooked on [cooked].
DateTime leftoversUseBy(DateTime cooked) => DateTime(
  cooked.year,
  cooked.month,
  cooked.day + kLeftoversFridgeDays,
);

/// The fields saved for a leftovers item: the usual ones, the photo as a
/// data URI (when there is one) and the day it was cooked.
Map<String, Object?> leftoversItemMap({
  required String name,
  required String fullness,
  required DateTime? expiration,
  required DateTime cooked,
  String image = '',
}) {
  return <String, Object?>{
    ...newItemMap(
      name: name,
      fullness: fullness,
      expiration: expiration,
      type: AddMode.leftovers.type,
      image: image,
    ),
    'cooked': isoDate(cooked),
  };
}

/// Saves to the local cache right away; Firebase sends it to the server
/// when there is a connection (#18), so an offline save doesn't hang.
Future<void> saveNewItem(Map<String, Object?> item) async {
  await queuedWrite(userRef('fridge_items').push().set(item));
}

/// How the item is being added. The stored `type` values are unchanged
/// from before the redesign.
enum AddMode {
  barcode('Packaged', Icons.qr_code_scanner, 'barcode'),
  produce('Produce', Icons.eco_outlined, 'produce'),
  leftovers('Leftovers', Icons.lunch_dining_outlined, 'leftovers');

  const AddMode(this.label, this.icon, this.type);
  final String label;
  final IconData icon;
  final String type;
}

const _produce = [
  'Apples',
  'Bananas',
  'Oranges',
  'Lettuce',
  'Tomatoes',
  'Spinach',
  'Avocados',
  'Carrots',
  'Strawberries',
  'Broccoli',
  'Onions',
  'Grapes',
];

/// Add-Item-Screen, built to the "Scan & Add Items" hi-fi mockup.
///
/// Every outside dependency (database, camera, product lookup, label OCR)
/// can be swapped out, so the form's behaviour is covered by widget tests.
class AddItemScreen extends StatefulWidget {
  const AddItemScreen({
    super.key,
    this.onSave,
    this.scanBarcode,
    this.lookup,
    this.readLabel,
    this.scanProduce,
    this.pickPhoto,
    this.now,
    this.listenForDeviceScans = true,
  });

  final SaveItem? onSave;
  final ScanBarcode? scanBarcode;
  final LookupProduct? lookup;
  final ReadLabel? readLabel;
  final ScanProduce? scanProduce;

  /// Camera or photo library for the leftovers photo. Tests pass a fake.
  final PickItemPhoto? pickPhoto;

  /// Fixed "today" for tests.
  final DateTime? now;

  /// Pick up items the ESP32 scanned (saved with expiration "PENDING") and
  /// finish them here, as the old screen did. Tests turn this off.
  final bool listenForDeviceScans;

  @override
  State<AddItemScreen> createState() => _AddItemScreenState();
}

class _AddItemScreenState extends State<AddItemScreen> {
  AddMode _mode = AddMode.barcode;

  final _name = TextEditingController();
  final _barcodeField = TextEditingController();
  String _barcode = '';
  ProductInfo? _product;
  bool _lookingUp = false;
  bool _barcodeUnknown = false;

  /// The scanner closed without a barcode (DT-1 R5/R6). The name box is
  /// shown anyway so the item can still be added.
  bool _scanMissed = false;

  DateTime? _expiration;
  String _fullness = kFullnessOptions.first;

  /// The "No date" chip is picked: Save stores the item without a date,
  /// the same as the "Save without a date" link.
  bool _noDate = false;

  /// Leftovers: the photo (kept as picked) and the day it was cooked. The
  /// use-by date follows the cooked date until the user sets their own.
  Uint8List? _photo;
  DateTime? _cooked;
  bool _useByEdited = false;

  bool _readingLabel = false;
  String? _labelMessage;
  String? _error;
  bool _saving = false;

  final List<String> _session = [];
  StreamSubscription<DatabaseEvent>? _deviceScans;

  DateTime get _today => widget.now ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    if (widget.listenForDeviceScans) {
      _listenForDeviceScans();
      // The hosted label reader sleeps when idle; wake it while the user
      // fills in the form so the date read is quick.
      unawaited(warmUpLabelReader());
      warmUpDateCamera();
    }
  }

  @override
  void dispose() {
    _deviceScans?.cancel();
    _name.dispose();
    _barcodeField.dispose();
    super.dispose();
  }

  /// The ESP32 writes a scanned product with expiration "PENDING". Remove
  /// the placeholder and load it into the form so the user can set the date.
  void _listenForDeviceScans() {
    try {
      final ref = userRef('fridge_items');
      _deviceScans = ref.onChildAdded.listen((event) {
        final value = event.snapshot.value;
        if (value is! Map) return;
        if (value['expiration'] != 'PENDING' || value['source'] != 'scan') {
          return;
        }
        ref.child(event.snapshot.key!).remove();
        if (!mounted) return;
        final name = (value['name'] ?? '').toString();
        final barcode = (value['barcode'] ?? '').toString();
        setState(() {
          _mode = AddMode.barcode;
          _barcode = barcode;
          _barcodeField.text = barcode;
          _product = name.isEmpty ? null : ProductInfo(name: name);
          _barcodeUnknown = name.isEmpty;
          _name.text = name;
          _expiration = null;
          _noDate = false;
          _labelMessage = 'Scanned on the fridge device. Set the date to save.';
        });
      });
    } on StateError {
      // Not signed in; nothing to listen to.
    }
  }

  /// Puts the leftovers defaults in place: cooked today, USDA use-by date.
  void _resetLeftovers() {
    final today = _today;
    _cooked = DateTime(today.year, today.month, today.day);
    _expiration = leftoversUseBy(_cooked!);
    _noDate = false;
    _useByEdited = false;
    _photo = null;
  }

  void _switchMode(AddMode mode) {
    if (mode == _mode) return;
    setState(() {
      final leaving = _mode;
      _mode = mode;
      _error = null;
      _labelMessage = null;
      if (mode == AddMode.leftovers) {
        _resetLeftovers();
      } else if (leaving == AddMode.leftovers) {
        _photo = null;
        _cooked = null;
        if (!_useByEdited) _expiration = null;
        _useByEdited = false;
      }
      if (mode != AddMode.barcode) {
        _name.clear();
        _barcode = '';
        _barcodeField.clear();
        _product = null;
        _barcodeUnknown = false;
        _scanMissed = false;
      }
    });
  }

  static Future<String?> _openScanner(BuildContext context) {
    return Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => const ScanScreen()));
  }

  static Future<String?> _openProduceScan(BuildContext context) {
    return Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const ProduceScanScreen()),
    );
  }

  /// The produce scanner saves the item itself; it shows up here in the
  /// "added this session" list so the user can keep going.
  Future<void> _scanProduce() async {
    final ScanProduce open = widget.scanProduce ?? _openProduceScan;
    final name = await open(context);
    if (name == null || !mounted) return;
    setState(() {
      _session.insert(0, name);
      _name.clear();
      _error = null;
    });
  }

  Future<void> _pickLeftoversPhoto(ImageSource source) async {
    final PickItemPhoto pick = widget.pickPhoto ?? pickItemPhoto;
    Uint8List? bytes;
    try {
      bytes = await pick(source);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Could not open the camera or photo library');
      return;
    }
    if (bytes == null || !mounted) return;
    if (!photoFitsLimit(bytes)) {
      setState(
        () => _error = 'That photo could not be used. Try another one',
      );
      return;
    }
    setState(() {
      _photo = bytes;
      _error = null;
    });
  }

  Future<void> _pickCooked() async {
    final today = _today;
    final day = DateTime(today.year, today.month, today.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: _cooked ?? day,
      firstDate: DateTime(day.year, day.month, day.day - 30),
      lastDate: day,
      helpText: 'Cooked on',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _cooked = picked;
      _error = null;
      // Keep the USDA date in step until the user picks their own.
      if (!_useByEdited) _expiration = leftoversUseBy(picked);
    });
  }

  Future<void> _scan() async {
    final ScanBarcode scan = widget.scanBarcode ?? _openScanner;
    final code = await scan(context);
    if (!mounted) return;
    if (code == null || code.trim().isEmpty) {
      if (_barcode.isEmpty) setState(() => _scanMissed = true);
      return;
    }
    _barcodeField.text = code;
    await _lookUp(code);
  }

  Future<void> _lookUp(String code) async {
    final trimmed = code.trim();
    if (trimmed.isEmpty) return;
    setState(() {
      _barcode = trimmed;
      _lookingUp = true;
      _barcodeUnknown = false;
      _scanMissed = false;
      _product = null;
      _error = null;
    });
    final LookupProduct lookup = widget.lookup ?? lookupProductCached;
    final product = await lookup(trimmed);
    if (!mounted) return;
    setState(() {
      _lookingUp = false;
      _product = product;
      _barcodeUnknown = product == null;
      _name.text = product?.name ?? '';
    });
  }

  Future<void> _readLabel() async {
    // Tests inject readLabel; they always use the fridge-camera path.
    Uint8List? photo;
    if (widget.readLabel == null) {
      final shot = await Navigator.of(context).push<Uint8List>(
        MaterialPageRoute(builder: (_) => const DateCameraScreen()),
      );
      if (shot == null || !mounted) return;
      if (shot.isNotEmpty) photo = shot;
    }
    setState(() {
      _readingLabel = true;
      _labelMessage = null;
    });
    final ReadLabel read = widget.readLabel ?? readExpirationFromLabel;
    final result = photo != null
        ? await readExpirationFromPhoto(photo)
        : await read();
    if (!mounted) return;
    setState(() {
      _readingLabel = false;
      if (result.date != null) {
        _expiration = result.date;
        _noDate = false;
        _error = null;
      } else {
        _labelMessage = result.message;
      }
    });
    // A label with only a manufacture date: the message is shown, and the
    // date picker opens so the expiration date can be typed in (#17).
    if (result.manufactureOnly) await _pickDate();
  }

  Future<void> _pickDate() async {
    final today = _today;
    final first = DateTime(today.year, today.month, today.day);
    var initial = _expiration ?? first;
    // Leftovers cooked a while ago can start before today.
    if (initial.isBefore(first)) initial = first;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: DateTime(2100),
      helpText: 'Expiration date',
    );
    if (picked != null && mounted) {
      setState(() {
        _expiration = picked;
        _useByEdited = true;
        _noDate = false;
        _error = null;
      });
    }
  }

  /// Quick chips under the date box: today plus [days].
  void _setDateIn(int days) {
    final today = _today;
    setState(() {
      _expiration = DateTime(today.year, today.month, today.day + days);
      _useByEdited = true;
      _noDate = false;
      _error = null;
    });
  }

  bool _isDateIn(int days) {
    final date = _expiration;
    if (date == null) return false;
    final today = _today;
    final target = DateTime(today.year, today.month, today.day + days);
    return date.year == target.year &&
        date.month == target.month &&
        date.day == target.day;
  }

  void _chooseNoDate() {
    setState(() {
      _noDate = true;
      _useByEdited = true;
      _expiration = null;
      _error = null;
    });
  }

  /// Validates and saves. Returns the saved name, or null if it did not save.
  ///
  /// With [withoutDate] the item is saved with no expiration date and shows
  /// "Needs date" on the Inventory-Screen until one is added (#16).
  Future<String?> _save({bool withoutDate = false}) async {
    final error = validateNewItem(
      name: _name.text,
      expiration: withoutDate ? _expiration ?? _today : _expiration,
      now: _today,
    );
    if (error != null) {
      setState(() => _error = error);
      return null;
    }

    final name = _name.text.trim();
    final photo = _photo;
    final item = _mode == AddMode.leftovers
        ? leftoversItemMap(
            name: name,
            fullness: _fullness,
            expiration: _expiration,
            cooked: _cooked ?? _today,
            image: photo == null ? '' : photoDataUri(photo),
          )
        : newItemMap(
            name: name,
            fullness: _fullness,
            expiration: _expiration,
            type: _mode.type,
            barcode: _mode == AddMode.barcode ? _barcode : '',
          );

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final SaveItem save = widget.onSave ?? saveNewItem;
      await save(item);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'Could not save. Check your connection and try again';
        });
      }
      return null;
    }
    if (mounted) setState(() => _saving = false);
    return name;
  }

  Future<void> _saveAndClose({bool withoutDate = false}) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final name = await _save(withoutDate: withoutDate);
    if (name == null) return;
    messenger.showSnackBar(
      SnackBar(content: Text('$name added to your fridge')),
    );
    if (navigator.canPop()) navigator.pop(true);
  }

  Future<void> _saveAndNext() async {
    final name = await _save(withoutDate: _noDate);
    if (name == null || !mounted) return;
    setState(() {
      _session.insert(0, name);
      _name.clear();
      _barcodeField.clear();
      _barcode = '';
      _product = null;
      _barcodeUnknown = false;
      _scanMissed = false;
      _expiration = null;
      _noDate = false;
      _fullness = kFullnessOptions.first;
      _labelMessage = null;
      if (_mode == AddMode.leftovers) _resetLeftovers();
    });
  }

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();

    return Scaffold(
      backgroundColor: Ft.scaffold,
      // The save bar handles the bottom inset itself so its white
      // background runs to the edge of the screen.
      body: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, box) {
            // Phone-width column on tablets and the web.
            final side = box.maxWidth > _maxContentWidth + 32
                ? (box.maxWidth - _maxContentWidth) / 2
                : 16.0;
            return Column(
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(side, 8, side, 8),
                  child: _buildHeader(canPop),
                ),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(side, 4, side, 24),
                    children: _buildForm(),
                  ),
                ),
                _buildActions(side),
              ],
            );
          },
        ),
      ),
    );
  }

  static const _maxContentWidth = 560.0;

  Widget _buildHeader(bool canPop) {
    return Row(
      children: [
        if (canPop) ...[
          IconButton(
            key: const Key('add_item_close'),
            tooltip: 'Close',
            style: IconButton.styleFrom(
              backgroundColor: Ft.card,
              foregroundColor: Ft.ink,
              minimumSize: const Size(48, 48),
              side: const BorderSide(color: Ft.borderSoft),
            ),
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.close, size: 20),
          ),
          const SizedBox(width: 12),
        ] else ...[
          const FreshTrackLogo(),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('QUICK INGEST', style: Ft.eyebrow),
              const SizedBox(height: 2),
              Semantics(
                header: true,
                child: const Text('Add to Fridge', style: Ft.heading),
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _buildForm() {
    return [
      _ModeTabs(selected: _mode, onSelected: _switchMode),
      const SizedBox(height: 14),
      _Section(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: _buildModeSection(),
        ),
      ),
      const SizedBox(height: 12),
      _Section(
        title: 'How full is it?',
        // Let the chips scroll to the card's edge.
        clip: true,
        child: FullnessPicker(
          selected: _fullness,
          onChanged: (option) => setState(() => _fullness = option),
        ),
      ),
      const SizedBox(height: 12),
      _buildDateField(),
      if (_error != null) ...[
        const SizedBox(height: 12),
        Semantics(
          liveRegion: true,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Ft.dangerSoft,
              borderRadius: BorderRadius.circular(Ft.radiusSmall),
            ),
            child: Row(
              children: [
                const Icon(Icons.error_outline, size: 17, color: Ft.danger),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _error!,
                    key: const Key('add_item_error'),
                    style: const TextStyle(
                      color: Ft.danger,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
      if (_session.isNotEmpty) ...[
        const SizedBox(height: 18),
        Text(
          'ADDED THIS SESSION (${_session.length})',
          style: Ft.eyebrow.copyWith(color: Ft.muted),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final name in _session)
              Chip(
                avatar: const Icon(
                  Icons.check_circle,
                  size: 16,
                  color: Ft.green,
                ),
                label: Text(name),
                backgroundColor: Ft.card,
                side: const BorderSide(color: Ft.borderSoft),
              ),
          ],
        ),
      ],
    ];
  }

  /// Save bar pinned under the form so it is always in reach.
  Widget _buildActions(double side) {
    return Container(
      decoration: const BoxDecoration(
        color: Ft.card,
        border: Border(top: BorderSide(color: Ft.borderSoft)),
      ),
      padding: EdgeInsets.fromLTRB(
        side,
        12,
        side,
        12 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Row(
        children: [
          Expanded(
            child: Tooltip(
              message: 'Save this item and add another',
              child: SizedBox(
                height: 52,
                child: OutlinedButton.icon(
                  key: const Key('add_item_save_next'),
                  onPressed: _saving ? null : _saveAndNext,
                  style: OutlinedButton.styleFrom(
                    backgroundColor: Ft.blueSoft,
                    foregroundColor: Ft.ink,
                    side: BorderSide.none,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(Ft.radiusSmall),
                    ),
                  ),
                  icon: const Icon(Icons.add_circle_outline, size: 20),
                  label: const Text(
                    'Add another',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SizedBox(
              height: 52,
              child: ElevatedButton.icon(
                key: const Key('add_item_save'),
                onPressed: _saving
                    ? null
                    : () => _saveAndClose(withoutDate: _noDate),
                style: ElevatedButton.styleFrom(
                  disabledBackgroundColor: Ft.green.withValues(alpha: 0.55),
                  disabledForegroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                icon: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.check_circle_outline, size: 20),
                label: const Text(
                  'Save',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildModeSection() {
    switch (_mode) {
      case AddMode.barcode:
        return [
          _CameraCard(onTap: _scan),
          const SizedBox(height: 12),
          TextField(
            key: const Key('add_item_barcode'),
            controller: _barcodeField,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.search,
            onSubmitted: _lookUp,
            decoration: Ft.input(
              hint: 'Or type the barcode number',
              icon: Icons.pin_outlined,
              suffix: IconButton(
                tooltip: 'Look up',
                onPressed: () => _lookUp(_barcodeField.text),
                icon: const Icon(Icons.arrow_forward),
              ),
            ),
          ),
          if (_lookingUp) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(minHeight: 3),
          ],
          if (_product != null) ...[
            const SizedBox(height: 12),
            _ProductCard(barcode: _barcode, product: _product!),
          ],
          if (_barcodeUnknown) ...[
            const SizedBox(height: 12),
            const _Notice(
              key: Key('add_item_barcode_unknown'),
              text: kBarcodeNotRecognized,
              color: Ft.warn,
              background: Ft.warnSoft,
            ),
          ],
          if (_scanMissed && _barcode.isEmpty) ...[
            const SizedBox(height: 12),
            const _Notice(
              key: Key('add_item_scan_missed'),
              text: kNoBarcodeScanned,
              color: Ft.warn,
              background: Ft.warnSoft,
            ),
          ],
          if ((_barcode.isNotEmpty || _scanMissed) && !_lookingUp) ...[
            const SizedBox(height: 12),
            _nameField('Item name'),
          ],
        ];
      case AddMode.produce:
        return [
          _ProduceScanCard(onTap: _scanProduce),
          const SizedBox(height: 14),
          const _OrDivider(text: 'or pick it yourself'),
          const SizedBox(height: 10),
          _nameField('Search fruits and vegetables'),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final p in _produce.where(
                (p) =>
                    _name.text.isEmpty ||
                    p.toLowerCase().contains(_name.text.toLowerCase()),
              ))
                ActionChip(
                  label: Text(p),
                  onPressed: () => setState(() {
                    _name.text = p;
                    _error = null;
                  }),
                  backgroundColor: p == _name.text ? Ft.greenSoft : Ft.field,
                  side: BorderSide.none,
                ),
            ],
          ),
        ];
      case AddMode.leftovers:
        return [
          _LeftoversPhotoCard(
            photo: _photo,
            cameraAvailable: itemPhotoCameraAvailable,
            onPick: _pickLeftoversPhoto,
            onRemove: () => setState(() => _photo = null),
          ),
          const SizedBox(height: 12),
          _nameField('e.g. Pizza, Rice, Pasta'),
          const SizedBox(height: 12),
          _CookedOnField(
            date: _cooked ?? _today,
            onTap: _pickCooked,
          ),
        ];
    }
  }

  /// Item name with the product photo (or the tab's icon) beside it.
  Widget _nameField(String hint) {
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Item name', style: Ft.label),
          const SizedBox(height: 6),
          Row(
            children: [
              _ProductPhoto(url: _product?.imageUrl ?? '', icon: _mode.icon),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  key: const Key('add_item_name'),
                  controller: _name,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (_) => setState(() => _error = null),
                  decoration: Ft.input(hint: hint, icon: Icons.edit_outlined),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static const _quickDates = [
    (label: '3 days', days: 3),
    (label: '1 week', days: 7),
    (label: '2 weeks', days: 14),
    (label: '1 month', days: 30),
  ];

  Widget _buildDateField() {
    final canReadLabel = _mode == AddMode.barcode;
    final expiration = _expiration;
    final String dateText;
    if (expiration != null) {
      dateText = displayDate(expiration);
    } else if (_noDate) {
      dateText = 'No date, shows as "Needs date"';
    } else {
      dateText = 'Select a date';
    }

    return _Section(
      title: 'Expiration date',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            label: 'Expiration date',
            child: InkWell(
              key: const Key('add_item_date'),
              onTap: _pickDate,
              borderRadius: BorderRadius.circular(Ft.radiusSmall),
              child: InputDecorator(
                decoration: Ft.input(
                  icon: Icons.calendar_today_outlined,
                  suffix: const Icon(
                    Icons.expand_more,
                    size: 20,
                    color: Ft.muted,
                  ),
                ),
                child: Text(
                  dateText,
                  style: TextStyle(
                    fontSize: 15,
                    color: expiration == null ? Ft.muted : Ft.ink,
                    fontWeight: expiration == null
                        ? FontWeight.w500
                        : FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: [
              for (final quick in _quickDates)
                _quickChip(
                  key: Key('add_item_quick_${quick.days}d'),
                  label: quick.label,
                  selected: _isDateIn(quick.days),
                  onSelected: () => _setDateIn(quick.days),
                ),
              _quickChip(
                key: const Key('add_item_quick_none'),
                label: 'No date',
                selected: _noDate,
                onSelected: _chooseNoDate,
              ),
            ],
          ),
          if (_mode == AddMode.leftovers) ...[
            const SizedBox(height: 8),
            const Text(
              kLeftoversNote,
              key: Key('add_item_usda_note'),
              style: TextStyle(color: Ft.muted, fontSize: 12.5),
            ),
          ],
          if (canReadLabel) ...[
            const SizedBox(height: 8),
            _readLabelButton(),
            if (_labelMessage == null && expiration == null) ...[
              const SizedBox(height: 8),
              const Text(
                'Hold the printed date close and steady, or pick it by hand.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Ft.muted, fontSize: 12.5),
              ),
            ],
          ],
          if (_labelMessage != null) ...[
            const SizedBox(height: 10),
            _Notice(
              key: const Key('add_item_notice'),
              text: _labelMessage!,
              color: Ft.warn,
              background: Ft.warnSoft,
            ),
          ],
          if (expiration == null && !_noDate) ...[
            const SizedBox(height: 4),
            Center(
              child: TextButton(
                key: const Key('add_item_save_no_date'),
                onPressed: _saving
                    ? null
                    : () => _saveAndClose(withoutDate: true),
                style: TextButton.styleFrom(
                  foregroundColor: Ft.greenDark,
                  minimumSize: const Size(48, 48),
                ),
                child: const Text(
                  'Save without a date',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _quickChip({
    required Key key,
    required String label,
    required bool selected,
    required VoidCallback onSelected,
  }) {
    return ChoiceChip(
      key: key,
      label: Text(label),
      selected: selected,
      onSelected: (_) => onSelected(),
      showCheckmark: false,
      selectedColor: Ft.greenSoft,
      backgroundColor: Ft.field,
      side: selected
          ? const BorderSide(color: Ft.green, width: 1.2)
          : BorderSide.none,
      labelStyle: TextStyle(
        color: selected ? Ft.greenDark : Ft.inkSoft,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
        fontSize: 13,
      ),
    );
  }

  /// Full-width button that reads the date off the package label.
  Widget _readLabelButton() {
    return SizedBox(
      height: 48,
      child: FilledButton.icon(
        key: const Key('add_item_read_label'),
        onPressed: _readingLabel ? null : _readLabel,
        style: FilledButton.styleFrom(
          backgroundColor: Ft.greenSoft,
          foregroundColor: Ft.greenDark,
          disabledBackgroundColor: Ft.greenSoft,
          disabledForegroundColor: Ft.greenDark,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Ft.radiusSmall),
          ),
          textStyle: const TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        icon: _readingLabel
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.document_scanner_outlined, size: 20),
        label: Text(
          _readingLabel ? 'Reading...' : 'Read the date from the label',
        ),
      ),
    );
  }
}

/// Segmented Packaged / Produce / Leftovers control.
class _ModeTabs extends StatelessWidget {
  const _ModeTabs({required this.selected, required this.onSelected});

  final AddMode selected;
  final ValueChanged<AddMode> onSelected;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Ft.card,
        borderRadius: BorderRadius.circular(Ft.radius),
        border: Border.all(color: Ft.borderSoft),
      ),
      child: Row(
        children: [
          for (final mode in AddMode.values)
            Expanded(child: _tab(mode, mode == selected)),
        ],
      ),
    );
  }

  Widget _tab(AddMode mode, bool isSelected) {
    final color = isSelected ? Colors.white : Ft.inkSoft;
    return Semantics(
      selected: isSelected,
      inMutuallyExclusiveGroup: true,
      child: Material(
        color: isSelected ? Ft.greenDark : Colors.transparent,
        borderRadius: BorderRadius.circular(Ft.radiusSmall),
        child: InkWell(
          key: Key('add_mode_${mode.name}'),
          onTap: () => onSelected(mode),
          borderRadius: BorderRadius.circular(Ft.radiusSmall),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(mode.icon, size: 17, color: color),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      mode.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: color,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The dark camera panel from the mockup, in the forest green of the
/// Fridge summary. Tapping it opens the full-screen scanner.
class _CameraCard extends StatelessWidget {
  const _CameraCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Open the camera to scan a barcode',
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: Ft.forest,
        borderRadius: BorderRadius.circular(Ft.radius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('add_item_open_camera'),
          onTap: onTap,
          child: SizedBox(
            height: 160,
            child: Stack(
              children: [
                const Positioned(
                  left: 10,
                  top: 10,
                  child: FtPill(
                    text: 'Camera ready',
                    icon: Icons.circle,
                    background: Color(0x1FFFFFFF),
                    foreground: Ft.mint,
                  ),
                ),
                Center(
                  child: SizedBox(
                    width: 220,
                    height: 96,
                    child: CustomPaint(painter: _CornerPainter()),
                  ),
                ),
                const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.qr_code_scanner,
                        color: Colors.white,
                        size: 32,
                      ),
                      SizedBox(height: 6),
                      Text(
                        'Tap to scan a barcode',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                const Positioned(
                  left: 12,
                  right: 12,
                  bottom: 10,
                  child: Text(
                    'Align the barcode inside the box',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Color(0xCCFFFFFF), fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Entry point to the produce photo scanner, at the top of the Produce tab.
class _ProduceScanCard extends StatelessWidget {
  const _ProduceScanCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Scan produce with the camera',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: Ft.forest,
        borderRadius: BorderRadius.circular(Ft.radius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('add_item_scan_produce'),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: Colors.white12,
                    borderRadius: BorderRadius.circular(Ft.radiusSmall),
                  ),
                  child: const Icon(
                    Icons.photo_camera_outlined,
                    color: Ft.mint,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Scan produce',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Snap a photo to see how fresh it looks and how '
                        'long it keeps.',
                        style: TextStyle(
                          color: Color(0xCCFFFFFF),
                          fontSize: 12.5,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  width: 32,
                  height: 32,
                  decoration: const BoxDecoration(
                    color: Ft.mint,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.arrow_forward_rounded,
                    color: Ft.forest,
                    size: 18,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "Add a photo" at the top of the Leftovers tab: take one or pick one, and
/// the thumbnail replaces the buttons once there is a photo.
class _LeftoversPhotoCard extends StatelessWidget {
  const _LeftoversPhotoCard({
    required this.photo,
    required this.cameraAvailable,
    required this.onPick,
    required this.onRemove,
  });

  final Uint8List? photo;
  final bool cameraAvailable;
  final void Function(ImageSource source) onPick;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final bytes = photo;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Ft.field,
        borderRadius: BorderRadius.circular(Ft.radius),
      ),
      child: bytes == null ? _empty() : _withPhoto(bytes),
    );
  }

  Widget _empty() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Row(
          children: [
            Icon(Icons.photo_camera_outlined, color: Ft.greenDark, size: 24),
            SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Add a photo',
                    style: TextStyle(
                      color: Ft.ink,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Optional. It shows next to the item in your fridge.',
                    style: TextStyle(color: Ft.muted, fontSize: 12.5),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            if (cameraAvailable) ...[
              Expanded(
                child: _button(
                  key: const Key('add_item_photo_camera'),
                  icon: Icons.photo_camera_outlined,
                  label: 'Take photo',
                  source: ImageSource.camera,
                ),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: _button(
                key: const Key('add_item_photo_library'),
                icon: Icons.photo_library_outlined,
                label: 'Choose photo',
                source: ImageSource.gallery,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _button({
    required Key key,
    required IconData icon,
    required String label,
    required ImageSource source,
  }) {
    return SizedBox(
      height: 48,
      child: FilledButton.icon(
        key: key,
        onPressed: () => onPick(source),
        style: FilledButton.styleFrom(
          backgroundColor: Ft.greenSoft,
          foregroundColor: Ft.greenDark,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Ft.radiusSmall),
          ),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
        ),
        icon: Icon(icon, size: 19),
        label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
  }

  Widget _withPhoto(Uint8List bytes) {
    return Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(Ft.radiusSmall),
          child: Image.memory(
            bytes,
            key: const Key('add_item_photo_thumb'),
            width: 72,
            height: 72,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) => const SizedBox(
              width: 72,
              height: 72,
              child: Icon(Icons.broken_image_outlined, color: Ft.muted),
            ),
          ),
        ),
        const SizedBox(width: 12),
        const Expanded(
          child: Text(
            'Photo added',
            style: TextStyle(
              color: Ft.ink,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        TextButton(
          key: const Key('add_item_photo_retake'),
          onPressed: () => onPick(
            cameraAvailable ? ImageSource.camera : ImageSource.gallery,
          ),
          style: TextButton.styleFrom(
            foregroundColor: Ft.greenDark,
            minimumSize: const Size(48, 48),
          ),
          child: const Text('Retake'),
        ),
        TextButton(
          key: const Key('add_item_photo_remove'),
          onPressed: onRemove,
          style: TextButton.styleFrom(
            foregroundColor: Ft.muted,
            minimumSize: const Size(48, 48),
          ),
          child: const Text('Remove'),
        ),
      ],
    );
  }
}

/// "Cooked on" date under the name on the Leftovers tab.
class _CookedOnField extends StatelessWidget {
  const _CookedOnField({required this.date, required this.onTap});

  final DateTime date;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Cooked on', style: Ft.label),
        const SizedBox(height: 6),
        Semantics(
          button: true,
          label: 'Cooked on',
          child: InkWell(
            key: const Key('add_item_cooked'),
            onTap: onTap,
            borderRadius: BorderRadius.circular(Ft.radiusSmall),
            child: InputDecorator(
              decoration: Ft.input(
                icon: Icons.soup_kitchen_outlined,
                suffix: const Icon(
                  Icons.expand_more,
                  size: 20,
                  color: Ft.muted,
                ),
              ),
              child: Text(
                displayDate(date),
                style: const TextStyle(
                  fontSize: 15,
                  color: Ft.ink,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A thin line with a word in the middle, e.g. "or pick it yourself".
class _OrDivider extends StatelessWidget {
  const _OrDivider({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Expanded(child: Divider(color: Ft.border, height: 1)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Text(
            text,
            style: const TextStyle(fontSize: 12, color: Ft.muted),
          ),
        ),
        const Expanded(child: Divider(color: Ft.border, height: 1)),
      ],
    );
  }
}

class _CornerPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Ft.mint
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    const len = 18.0;
    final w = size.width;
    final h = size.height;
    final corners = [
      const [Offset(0, len), Offset.zero, Offset(len, 0)],
      [Offset(w - len, 0), Offset(w, 0), Offset(w, len)],
      [Offset(0, h - len), Offset(0, h), Offset(len, h)],
      [Offset(w - len, h), Offset(w, h), Offset(w, h - len)],
    ];
    for (final c in corners) {
      final path = Path()
        ..moveTo(c[0].dx, c[0].dy)
        ..lineTo(c[1].dx, c[1].dy)
        ..lineTo(c[2].dx, c[2].dy);
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// What Open Food Facts returned for the scanned barcode: name, brand and
/// size, with the ingredients list a tap away. The photo sits next to the
/// name box below it.
class _ProductCard extends StatefulWidget {
  const _ProductCard({required this.barcode, required this.product});

  final String barcode;
  final ProductInfo product;

  @override
  State<_ProductCard> createState() => _ProductCardState();
}

class _ProductCardState extends State<_ProductCard> {
  bool _showIngredients = false;

  @override
  Widget build(BuildContext context) {
    final product = widget.product;
    final subtitle = [
      if (product.brand.isNotEmpty) product.brand,
      if (product.quantity.isNotEmpty) product.quantity,
    ].join(' · ');

    return Container(
      key: const Key('add_item_product'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Ft.scaffold,
        borderRadius: BorderRadius.circular(Ft.radiusSmall),
        border: Border.all(color: Ft.borderSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FtPill(
                      text: 'UPC ${widget.barcode}',
                      background: Ft.blueSoft,
                      foreground: Ft.inkSoft,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      product.name,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Ft.ink,
                      ),
                    ),
                    if (subtitle.isNotEmpty)
                      Text(
                        subtitle,
                        style: const TextStyle(fontSize: 12, color: Ft.muted),
                      ),
                  ],
                ),
              ),
              const Icon(Icons.verified, color: Ft.green, size: 20),
            ],
          ),
          if (product.ingredients.isNotEmpty) ...[
            const SizedBox(height: 8),
            InkWell(
              key: const Key('add_item_ingredients_toggle'),
              onTap: () => setState(() => _showIngredients = !_showIngredients),
              child: Row(
                children: [
                  Text(
                    _showIngredients ? 'Hide ingredients' : 'Show ingredients',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Ft.greenDark,
                    ),
                  ),
                  Icon(
                    _showIngredients ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                    color: Ft.greenDark,
                  ),
                ],
              ),
            ),
            if (_showIngredients) ...[
              const SizedBox(height: 4),
              Text(
                product.ingredients,
                key: const Key('add_item_ingredients'),
                style: const TextStyle(
                  fontSize: 12,
                  color: Ft.inkSoft,
                  height: 1.4,
                ),
              ),
            ],
          ],
          const SizedBox(height: 6),
          const Text(
            'Product data from Open Food Facts',
            style: TextStyle(fontSize: 10, color: Ft.muted),
          ),
        ],
      ),
    );
  }
}

/// Front-of-pack photo from Open Food Facts, with the tab's icon standing
/// in while it loads or when there is none.
class _ProductPhoto extends StatelessWidget {
  const _ProductPhoto({required this.url, required this.icon});

  static const _size = 48.0;

  final String url;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      width: _size,
      height: _size,
      decoration: BoxDecoration(
        color: Ft.greenSoft,
        borderRadius: BorderRadius.circular(Ft.radiusSmall),
      ),
      child: Icon(icon, color: Ft.greenDark, size: 22),
    );
    if (url.isEmpty) return placeholder;
    return ClipRRect(
      borderRadius: BorderRadius.circular(Ft.radiusSmall),
      child: SourceImage(
        src: url,
        width: _size,
        height: _size,
        placeholder: placeholder,
      ),
    );
  }
}

/// White card around one part of the form, with an optional heading.
class _Section extends StatelessWidget {
  const _Section({required this.child, this.title, this.clip = false});

  final Widget child;
  final String? title;

  /// Clip to the card's rounded edge, for rows that scroll sideways.
  final bool clip;

  @override
  Widget build(BuildContext context) {
    final heading = title;
    return Container(
      clipBehavior: clip ? Clip.antiAlias : Clip.none,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Ft.card,
        borderRadius: BorderRadius.circular(Ft.radius),
        border: Border.all(color: Ft.borderSoft),
        boxShadow: Ft.cardShadow,
      ),
      child: heading == null
          ? child
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  header: true,
                  child: Text(heading, style: Ft.sectionTitle),
                ),
                const SizedBox(height: 10),
                child,
              ],
            ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({
    super.key,
    required this.text,
    required this.color,
    required this.background,
  });

  final String text;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(text, style: TextStyle(color: color, fontSize: 13)),
          ),
        ],
      ),
    );
  }
}
