import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../services/label_reader.dart';
import '../services/produce_reader.dart';
import '../theme/freshtrack.dart';
import '../widgets/freshtrack_chrome.dart';
import '../widgets/fullness_picker.dart';
import '../widgets/produce_result_view.dart';
import 'add_item_screen.dart';

/// Gets a photo from the camera or the photo library, already shrunk.
/// Null when the user backs out.
typedef PickProducePhoto = Future<Uint8List?> Function(ImageSource source);

/// Asks the server about one photo. Throws [ProduceError].
typedef ReadProduce = Future<ProduceResult> Function(Uint8List photo);

/// The picker shrinks the photo on the phone (long side at most
/// [kProducePhotoMaxSide]) so the upload is small and quick.
Future<Uint8List?> pickProducePhoto(ImageSource source) async {
  final file = await ImagePicker().pickImage(
    source: source,
    maxWidth: kProducePhotoMaxSide,
    maxHeight: kProducePhotoMaxSide,
    imageQuality: 80,
    // Skips the photo-library permission prompt on iOS.
    requestFullMetadata: false,
  );
  if (file == null) return null;
  return file.readAsBytes();
}

/// Phones and the web can take a photo; desktop builds can only pick one.
bool get _cameraAvailable =>
    kIsWeb ||
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS;

enum _Stage { start, confirm, loading, result, error }

/// Take or pick a photo of fruit or vegetables and see what it is, how it
/// looks, how to store it and how long it keeps, then add it to the fridge
/// in one tap.
///
/// Nothing is sent to the server until the user confirms the photo. Pops
/// with the added item's name, or null.
class ProduceScanScreen extends StatefulWidget {
  const ProduceScanScreen({
    super.key,
    this.pickPhoto,
    this.readProduce,
    this.onSave,
    this.now,
    this.warmUp = true,
    this.cameraAvailable,
  });

  final PickProducePhoto? pickPhoto;
  final ReadProduce? readProduce;
  final SaveItem? onSave;

  /// Fixed "today" for tests.
  final DateTime? now;

  /// Wake the hosted server when the screen opens. Tests turn this off.
  final bool warmUp;

  /// Show the "Take a photo" button. Defaults to phones and the web.
  final bool? cameraAvailable;

  @override
  State<ProduceScanScreen> createState() => _ProduceScanScreenState();
}

class _ProduceScanScreenState extends State<ProduceScanScreen> {
  _Stage _stage = _Stage.start;
  Uint8List? _photo;
  ImageSource _lastSource = ImageSource.camera;
  ProduceResult? _result;
  ProduceError? _error;
  bool _picking = false;
  bool _saving = false;
  bool _saved = false;
  String _fullness = kFullnessOptions.first;

  /// Where it will go and whether it's whole or cut. Null until the user
  /// changes the server's pick.
  StorageSpot? _spot;
  ProduceCut? _cut;

  /// Shown when the server takes a while (it may be waking up).
  bool _slow = false;
  Timer? _slowTimer;

  DateTime get _today => widget.now ?? DateTime.now();

  bool get _canUseCamera => widget.cameraAvailable ?? _cameraAvailable;

  @override
  void initState() {
    super.initState();
    if (!_canUseCamera) _lastSource = ImageSource.gallery;
    // Free health check, so the server is awake by the time the photo is
    // ready. It does not use any photo-check credits.
    if (widget.warmUp) unawaited(warmUpLabelReader());
  }

  @override
  void dispose() {
    _slowTimer?.cancel();
    super.dispose();
  }

  Future<void> _pick(ImageSource source) async {
    if (_picking) return;
    _picking = true;
    _lastSource = source;
    final messenger = ScaffoldMessenger.of(context);
    Uint8List? bytes;
    var failed = false;
    try {
      final PickProducePhoto pick = widget.pickPhoto ?? pickProducePhoto;
      bytes = await pick(source);
    } catch (_) {
      failed = true;
    } finally {
      _picking = false;
    }
    if (!mounted) return;
    if (failed) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            source == ImageSource.camera
                ? 'The camera could not open. Check camera access in your '
                      'settings, or choose a photo instead.'
                : 'Could not open your photos. Please try again.',
          ),
        ),
      );
      return;
    }
    if (bytes == null || bytes.isEmpty) return;
    setState(() {
      _photo = bytes;
      _result = null;
      _error = null;
      _saved = false;
      _stage = _Stage.confirm;
    });
  }

  /// Sends the confirmed photo. A photo that was already checked comes
  /// straight from memory without a trip to the server.
  Future<void> _check() async {
    final photo = _photo;
    if (photo == null || _stage == _Stage.loading) return;
    final custom = widget.readProduce;
    final known = custom == null ? defaultProduceReader.cachedFor(photo) : null;
    if (known != null) {
      _showResult(known);
      return;
    }

    _slowTimer?.cancel();
    setState(() {
      _stage = _Stage.loading;
      _error = null;
      _slow = false;
    });
    _slowTimer = Timer(const Duration(seconds: 8), () {
      if (mounted) setState(() => _slow = true);
    });

    ProduceResult? result;
    ProduceError? error;
    try {
      final ReadProduce read = custom ?? defaultProduceReader.read;
      result = await read(photo);
    } on ProduceError catch (e) {
      error = e;
    } catch (_) {
      error = const ProduceError(ProduceErrorKind.badResponse);
    }
    _slowTimer?.cancel();
    if (!mounted || !identical(photo, _photo)) return;
    if (result != null) {
      _showResult(result);
    } else {
      setState(() {
        _error = error;
        _stage = _Stage.error;
      });
    }
  }

  void _showResult(ProduceResult result) {
    setState(() {
      _result = result;
      _saved = false;
      _fullness = kFullnessOptions.first;
      _spot = null;
      _cut = null;
      _stage = _Stage.result;
    });
  }

  void _retake() {
    setState(() {
      _photo = null;
      _result = null;
      _error = null;
      _stage = _Stage.start;
    });
    _pick(_lastSource);
  }

  Future<void> _add() async {
    final result = _result;
    if (result == null || _saving || _saved) return;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final item = newItemMap(
      name: result.name,
      fullness: _fullness,
      expiration: result.useByFor(
        _today,
        _spot ?? result.defaultSpot,
        _cut ?? result.state,
      ),
      type: AddMode.produce.type,
    );
    setState(() => _saving = true);
    try {
      final SaveItem save = widget.onSave ?? saveNewItem;
      await save(item);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Could not save. Check your connection and try again'),
        ),
      );
      return;
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _saved = true;
    });
    messenger.showSnackBar(
      SnackBar(content: Text('${result.name} added to your fridge')),
    );
    if (navigator.canPop()) navigator.pop(result.name);
  }

  String get _subtitle => switch (_stage) {
    _Stage.start => 'Photo of one fruit or vegetable',
    _Stage.confirm => 'Check the photo before sending',
    _Stage.loading => 'Looking closely...',
    _Stage.result => 'Here is what we found',
    _Stage.error => 'No answer this time',
  };

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();
    return Scaffold(
      backgroundColor: Ft.scaffold,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            // Phone-width column, also on a wide web window.
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                Row(
                  children: [
                    if (canPop)
                      IconButton(
                        key: const Key('produce_back'),
                        tooltip: 'Back',
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.arrow_back, color: Ft.ink),
                      ),
                    const FreshTrackLogo(size: 28),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Scan produce',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: Ft.ink,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Text('PRODUCE CHECK', style: Ft.eyebrow),
                const SizedBox(height: 2),
                Text(
                  _subtitle,
                  key: const Key('produce_stage_title'),
                  style: Ft.heading,
                ),
                const SizedBox(height: 16),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  child: KeyedSubtree(
                    key: ValueKey(_stage),
                    child: _buildStage(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStage() {
    switch (_stage) {
      case _Stage.start:
        return _StartPanel(
          canUseCamera: _canUseCamera,
          busy: _picking,
          onCamera: () => _pick(ImageSource.camera),
          onLibrary: () => _pick(ImageSource.gallery),
        );
      case _Stage.confirm:
        return _ConfirmPanel(
          photo: _photo!,
          onConfirm: _check,
          onRetake: _retake,
        );
      case _Stage.loading:
        return _LoadingPanel(photo: _photo!, slow: _slow);
      case _Stage.result:
        return ProduceResultView(
          result: _result!,
          today: _today,
          photo: _photo,
          saving: _saving,
          saved: _saved,
          fullness: _fullness,
          onFullnessChanged: (v) => setState(() => _fullness = v),
          spot: _spot,
          cut: _cut,
          onSpotChanged: (v) => setState(() => _spot = v),
          onCutChanged: (v) => setState(() => _cut = v),
          onAdd: _add,
          onRetake: _retake,
        );
      case _Stage.error:
        final error =
            _error ?? const ProduceError(ProduceErrorKind.badResponse);
        return ProduceErrorView(
          error: error,
          onRetake: _retake,
          onTryAgain: _check,
          onAddByHand: () => Navigator.of(context).maybePop(),
        );
    }
  }
}

/// First step: what to photograph, and the two ways to get a photo.
class _StartPanel extends StatelessWidget {
  const _StartPanel({
    required this.canUseCamera,
    required this.busy,
    required this.onCamera,
    required this.onLibrary,
  });

  final bool canUseCamera;
  final bool busy;
  final VoidCallback onCamera;
  final VoidCallback onLibrary;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Ft.forest,
            borderRadius: BorderRadius.circular(24),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _HeroIcon(),
              SizedBox(height: 14),
              Text(
                "What's fresh today?",
                style: TextStyle(
                  fontSize: 22,
                  height: 1.15,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                  letterSpacing: -0.5,
                ),
              ),
              SizedBox(height: 6),
              Text(
                "Take a photo and you'll see what it is, how fresh it looks, "
                'where to keep it and how long it lasts.',
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.4,
                  fontWeight: FontWeight.w500,
                  color: Color(0xCCFFFFFF),
                ),
              ),
              SizedBox(height: 16),
              _Hint(
                icon: Icons.center_focus_strong_outlined,
                text: 'One item, close up, filling the frame',
              ),
              SizedBox(height: 8),
              _Hint(
                icon: Icons.wb_sunny_outlined,
                text: 'Good light, no glare or heavy shadows',
              ),
              SizedBox(height: 8),
              _Hint(
                icon: Icons.lock_outline,
                text: 'Nothing is sent until you confirm the photo',
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        if (canUseCamera) ...[
          SizedBox(
            height: 52,
            child: ElevatedButton.icon(
              key: const Key('produce_take_photo'),
              onPressed: busy ? null : onCamera,
              icon: const Icon(Icons.photo_camera_outlined),
              label: const Text(
                'Take a photo',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        SizedBox(
          height: canUseCamera ? 48 : 52,
          child: OutlinedButton.icon(
            key: const Key('produce_pick_photo'),
            onPressed: busy ? null : onLibrary,
            style: OutlinedButton.styleFrom(
              backgroundColor: canUseCamera ? Ft.blueSoft : Ft.green,
              foregroundColor: canUseCamera ? Ft.ink : Colors.white,
              side: BorderSide.none,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(Ft.radiusSmall),
              ),
            ),
            icon: const Icon(Icons.photo_library_outlined),
            label: const Text(
              'Choose from library',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ],
    );
  }
}

class _HeroIcon extends StatelessWidget {
  const _HeroIcon();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        color: Colors.white12,
        borderRadius: BorderRadius.circular(Ft.radius),
      ),
      child: const Icon(Icons.eco_outlined, color: Ft.mint, size: 28),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: Ft.mint),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
        ),
      ],
    );
  }
}

/// The photo, big, framed like the rest of the cards.
class _PhotoFrame extends StatelessWidget {
  const _PhotoFrame({required this.photo, this.overlay});

  final Uint8List photo;
  final Widget? overlay;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 340),
        child: AspectRatio(
          aspectRatio: 4 / 3,
          child: Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: Ft.forest),
              Image.memory(
                photo,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                semanticLabel: 'Your photo',
                errorBuilder: (_, _, _) => const Center(
                  child: Icon(
                    Icons.image_not_supported_outlined,
                    color: Ft.mint,
                    size: 36,
                  ),
                ),
              ),
              if (overlay != null) overlay!,
            ],
          ),
        ),
      ),
    );
  }
}

/// Second step: look at the photo before anything is sent.
class _ConfirmPanel extends StatelessWidget {
  const _ConfirmPanel({
    required this.photo,
    required this.onConfirm,
    required this.onRetake,
  });

  final Uint8List photo;
  final VoidCallback onConfirm;
  final VoidCallback onRetake;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PhotoFrame(photo: photo),
        const SizedBox(height: 14),
        const Text(
          'Is the food clear and in focus? We only check it when you tap '
          'Check produce.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, height: 1.4, color: Ft.muted),
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 52,
          child: ElevatedButton.icon(
            key: const Key('produce_confirm'),
            onPressed: onConfirm,
            icon: const Icon(Icons.eco_outlined),
            label: const Text(
              'Check produce',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 48,
          child: OutlinedButton.icon(
            key: const Key('produce_confirm_retake'),
            onPressed: onRetake,
            style: OutlinedButton.styleFrom(
              backgroundColor: Ft.blueSoft,
              foregroundColor: Ft.ink,
              side: BorderSide.none,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(Ft.radiusSmall),
              ),
            ),
            icon: const Icon(Icons.photo_camera_outlined),
            label: const Text(
              'Retake',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ],
    );
  }
}

/// Third step: the photo with a light sweeping over it, and grey
/// placeholders where the answer will go.
class _LoadingPanel extends StatelessWidget {
  const _LoadingPanel({required this.photo, required this.slow});

  final Uint8List photo;
  final bool slow;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      label: 'Checking your photo',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _PhotoFrame(
            photo: photo,
            overlay: const Stack(
              fit: StackFit.expand,
              children: [
                _Shimmer(),
                Positioned(
                  left: 12,
                  bottom: 12,
                  child: FtPill(
                    text: 'Looking closely...',
                    icon: Icons.circle,
                    background: Ft.forest,
                    foreground: Ft.mint,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Ft.card,
              borderRadius: BorderRadius.circular(20),
              boxShadow: Ft.cardShadow,
            ),
            child: const Stack(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Bone(width: 70, height: 18),
                    SizedBox(height: 10),
                    _Bone(width: 170, height: 24),
                    SizedBox(height: 16),
                    _Bone(height: 54),
                    SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(child: _Bone(height: 76)),
                        SizedBox(width: 8),
                        Expanded(child: _Bone(height: 76)),
                        SizedBox(width: 8),
                        Expanded(child: _Bone(height: 76)),
                      ],
                    ),
                  ],
                ),
                Positioned.fill(child: _Shimmer(strength: 0.7)),
              ],
            ),
          ),
          if (slow) ...[
            const SizedBox(height: 12),
            const Text(
              'Still working. The server may be waking up, which can take '
              'up to a minute.',
              key: Key('produce_slow'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: Ft.muted),
            ),
          ],
        ],
      ),
    );
  }
}

/// A grey placeholder bar.
class _Bone extends StatelessWidget {
  const _Bone({this.width, required this.height});

  final double? width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: Ft.field,
        borderRadius: BorderRadius.circular(10),
      ),
    );
  }
}

/// A soft band of light that sweeps left to right, over whatever is under
/// it. Stands still when the system asks for reduced motion.
class _Shimmer extends StatefulWidget {
  const _Shimmer({this.strength = 0.35});

  /// How bright the band is, 0 to 1.
  final double strength;

  @override
  State<_Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<_Shimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final light = Colors.white.withValues(alpha: widget.strength);
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          // The band starts off the left edge and ends off the right one.
          final x = -3.0 + 4.0 * _controller.value;
          return DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment(x, -0.3),
                end: Alignment(x + 2.0, 0.3),
                colors: [Colors.transparent, light, Colors.transparent],
              ),
            ),
          );
        },
      ),
    );
  }
}
