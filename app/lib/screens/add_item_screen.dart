import 'dart:async';
import 'dart:typed_data';

import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';

import '../services/label_reader.dart';
import '../services/product_cache.dart';
import '../services/product_lookup.dart';
import '../services/offline_sync.dart';
import '../services/user_db.dart';
import '../theme/freshtrack.dart';
import '../utils/item_validation.dart';
import '../widgets/freshtrack_chrome.dart';
import 'date_camera_screen.dart';
import 'scan_screen.dart';

typedef SaveItem = Future<void> Function(Map<String, Object?> item);
typedef ScanBarcode = Future<String?> Function(BuildContext context);
typedef LookupProduct = Future<ProductInfo?> Function(String barcode);
typedef ReadLabel = Future<LabelReadResult> Function();

/// How the item is being added. The stored `type` values are unchanged
/// from before the redesign.
enum AddMode {
  barcode('Barcode', Icons.qr_code_scanner, 'barcode'),
  produce('Produce', Icons.eco_outlined, 'produce'),
  leftovers('Leftovers', Icons.lunch_dining_outlined, 'leftovers');

  const AddMode(this.label, this.icon, this.type);
  final String label;
  final IconData icon;
  final String type;
}

const _fullnessOptions = ['🌕 Full', '🌔 3/4', '🌓 1/2', '🌒 1/4', '🌑 Empty'];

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
    this.now,
    this.listenForDeviceScans = true,
  });

  final SaveItem? onSave;
  final ScanBarcode? scanBarcode;
  final LookupProduct? lookup;
  final ReadLabel? readLabel;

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
  String _fullness = _fullnessOptions.first;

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
          _labelMessage = 'Scanned on the fridge device. Set the date to save.';
        });
      });
    } on StateError {
      // Not signed in; nothing to listen to.
    }
  }

  void _switchMode(AddMode mode) {
    if (mode == _mode) return;
    setState(() {
      _mode = mode;
      _error = null;
      _labelMessage = null;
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

  /// Saves to the local cache right away; Firebase sends it to the server
  /// when there is a connection (#18), so an offline save doesn't hang.
  static Future<void> _saveToFirebase(Map<String, Object?> item) async {
    await queuedWrite(userRef('fridge_items').push().set(item));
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
    final picked = await showDatePicker(
      context: context,
      initialDate: _expiration ?? today,
      firstDate: DateTime(today.year, today.month, today.day),
      lastDate: DateTime(2100),
      helpText: 'Expiration date',
    );
    if (picked != null && mounted) {
      setState(() {
        _expiration = picked;
        _error = null;
      });
    }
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
    final item = <String, Object?>{
      'name': name,
      'fullness': _fullness,
      'expiration': _expiration == null ? '' : isoDate(_expiration!),
      'type': _mode.type,
      'barcode': _mode == AddMode.barcode ? _barcode : '',
    };

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final SaveItem save = widget.onSave ?? _saveToFirebase;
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
    final name = await _save();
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
      _fullness = _fullnessOptions.first;
      _labelMessage = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();

    return Scaffold(
      backgroundColor: Ft.scaffold,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Row(
              children: [
                if (canPop)
                  IconButton(
                    tooltip: 'Back',
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.arrow_back, color: Ft.ink),
                  ),
                const FreshTrackLogo(size: 28),
                const SizedBox(width: 8),
                const Text(
                  'Scan Add',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: Ft.ink,
                  ),
                ),
                const Spacer(),
                const FreshTrackAvatar(),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                boxShadow: Ft.cardShadow,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('QUICK INGEST', style: Ft.eyebrow),
                            SizedBox(height: 2),
                            Text('Add to Fridge', style: Ft.heading),
                          ],
                        ),
                      ),
                      if (canPop)
                        IconButton(
                          key: const Key('add_item_close'),
                          tooltip: 'Close',
                          style: IconButton.styleFrom(
                            backgroundColor: Ft.field,
                          ),
                          onPressed: () => Navigator.of(context).maybePop(),
                          icon: const Icon(Icons.close, size: 20),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _ModeTabs(selected: _mode, onSelected: _switchMode),
                  const SizedBox(height: 14),
                  ..._buildModeSection(),
                  const SizedBox(height: 16),
                  const Text('How full is it?', style: Ft.label),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final option in _fullnessOptions)
                        ChoiceChip(
                          label: Text(option),
                          selected: option == _fullness,
                          onSelected: (_) => setState(() => _fullness = option),
                          showCheckmark: false,
                          selectedColor: Ft.greenSoft,
                          backgroundColor: Ft.field,
                          side: BorderSide.none,
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _buildDateField(),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Semantics(
                      liveRegion: true,
                      child: Row(
                        children: [
                          const Icon(
                            Icons.error_outline,
                            size: 16,
                            color: Ft.danger,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _error!,
                              key: const Key('add_item_error'),
                              style: const TextStyle(
                                color: Ft.danger,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 52,
              child: ElevatedButton.icon(
                key: const Key('add_item_save'),
                onPressed: _saving ? null : _saveAndClose,
                icon: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.check_circle_outline),
                label: const Text(
                  'Save',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 48,
              child: OutlinedButton.icon(
                key: const Key('add_item_save_next'),
                onPressed: _saving ? null : _saveAndNext,
                style: OutlinedButton.styleFrom(
                  backgroundColor: Ft.blueSoft,
                  foregroundColor: Ft.ink,
                  side: BorderSide.none,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(Ft.radiusSmall),
                  ),
                ),
                icon: const Icon(Icons.add_circle_outline),
                label: const Text(
                  'Save & Add Another',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ),
            if (_expiration == null)
              TextButton(
                key: const Key('add_item_save_no_date'),
                onPressed: _saving
                    ? null
                    : () => _saveAndClose(withoutDate: true),
                child: const Text('Save without a date'),
              ),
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
                      backgroundColor: Colors.white,
                      side: const BorderSide(color: Ft.borderSoft),
                    ),
                ],
              ),
            ],
          ],
        ),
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
        return [_nameField('e.g. Pizza, Rice, Pasta')];
    }
  }

  Widget _nameField(String hint) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Item name', style: Ft.label),
        const SizedBox(height: 6),
        TextField(
          key: const Key('add_item_name'),
          controller: _name,
          textCapitalization: TextCapitalization.sentences,
          onChanged: (_) => setState(() => _error = null),
          decoration: Ft.input(hint: hint, icon: Icons.edit_outlined),
        ),
      ],
    );
  }

  Widget _buildDateField() {
    final canReadLabel = _mode != AddMode.produce;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Ft.card,
        borderRadius: BorderRadius.circular(Ft.radiusSmall),
        border: Border.all(color: Ft.borderSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Expiration Date', style: Ft.label),
          const SizedBox(height: 8),
          InkWell(
            key: const Key('add_item_date'),
            onTap: _pickDate,
            borderRadius: BorderRadius.circular(Ft.radiusSmall),
            child: InputDecorator(
              decoration: Ft.input(icon: Icons.calendar_today_outlined),
              child: Text(
                _expiration == null
                    ? 'Select a date'
                    : displayDate(_expiration!),
                style: TextStyle(
                  fontSize: 15,
                  color: _expiration == null ? Ft.muted : Ft.ink,
                  fontWeight: _expiration == null
                      ? FontWeight.w400
                      : FontWeight.w600,
                ),
              ),
            ),
          ),
          if (canReadLabel) ...[
            const SizedBox(height: 12),
            _readLabelButton(),
            if (_labelMessage == null && _expiration == null) ...[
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
        ],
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

class _ModeTabs extends StatelessWidget {
  const _ModeTabs({required this.selected, required this.onSelected});

  final AddMode selected;
  final ValueChanged<AddMode> onSelected;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Ft.field,
        borderRadius: BorderRadius.circular(Ft.radiusSmall),
      ),
      child: Row(
        children: [
          for (final mode in AddMode.values)
            Expanded(
              child: GestureDetector(
                key: Key('add_mode_${mode.name}'),
                onTap: () => onSelected(mode),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  decoration: BoxDecoration(
                    color: mode == selected ? Colors.white : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: mode == selected ? Ft.cardShadow : null,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        mode.icon,
                        size: 15,
                        color: mode == selected ? Ft.greenDark : Ft.muted,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          mode.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: mode == selected ? Ft.greenDark : Ft.muted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The dark camera panel from the mockup. Tapping it opens the full-screen
/// scanner.
class _CameraCard extends StatelessWidget {
  const _CameraCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Open the camera to scan a barcode',
      child: GestureDetector(
        key: const Key('add_item_open_camera'),
        onTap: onTap,
        child: Container(
          height: 170,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Ft.radius),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF1F2A37), Color(0xFF334155)],
            ),
          ),
          child: Stack(
            children: [
              const Positioned(
                left: 10,
                top: 10,
                child: FtPill(
                  text: 'Camera ready',
                  icon: Icons.circle,
                  background: Color(0x33000000),
                  foreground: Color(0xFF6EE7B7),
                ),
              ),
              Center(
                child: SizedBox(
                  width: 220,
                  height: 100,
                  child: CustomPaint(painter: _CornerPainter()),
                ),
              ),
              const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.qr_code_scanner, color: Colors.white, size: 34),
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
                bottom: 10,
                child: Text(
                  'Align the barcode inside the box',
                  style: TextStyle(color: Colors.white70, fontSize: 11),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CornerPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Ft.green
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

/// What Open Food Facts returned for the scanned barcode: photo, name,
/// brand and size, with the ingredients list a tap away.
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
              _ProductPhoto(url: product.imageUrl),
              const SizedBox(width: 12),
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

/// Front-of-pack photo from Open Food Facts, with an icon standing in
/// while it loads or when there is none.
class _ProductPhoto extends StatelessWidget {
  const _ProductPhoto({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        color: Ft.greenSoft,
        borderRadius: BorderRadius.circular(10),
      ),
      child: const Icon(Icons.inventory_2_outlined, color: Ft.greenDark),
    );
    if (url.isEmpty) return placeholder;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.network(
        url,
        width: 56,
        height: 56,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => placeholder,
        loadingBuilder: (_, child, progress) =>
            progress == null ? child : placeholder,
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
