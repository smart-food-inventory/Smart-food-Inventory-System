import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

/// What [DateCameraScreen] pops with when the user would rather use the
/// fridge camera than the phone.
final Uint8List kUseFridgeCamera = Uint8List(0);

Future<List<CameraDescription>>? _cameraList;

/// Looks up the device's cameras once and reuses the answer, so the date
/// camera does not have to wait for it when it opens.
Future<List<CameraDescription>> _loadCameras() {
  final pending = _cameraList ??= availableCameras();
  pending.catchError((Object _) {
    _cameraList = null;
    return <CameraDescription>[];
  });
  return pending;
}

/// Starts the camera lookup early (for example when the add-item screen
/// opens). Failures are ignored; the camera screen reports them itself.
void warmUpDateCamera() {
  // On the web this would ask for the camera before the barcode scanner has
  // had its turn, so only phones get the head start.
  if (kIsWeb) return;
  _loadCameras().then((_) {}, onError: (Object _) {});
}

/// Opens the phone camera so the printed expiration date can be photographed.
///
/// Pops with the photo's bytes, [kUseFridgeCamera] when the user picks the
/// fridge camera instead, or null if they back out. Sending the photo to the
/// label reader is left to the caller.
class DateCameraScreen extends StatefulWidget {
  const DateCameraScreen({super.key});

  @override
  State<DateCameraScreen> createState() => _DateCameraScreenState();
}

class _DateCameraScreenState extends State<DateCameraScreen> {
  CameraController? _controller;
  String? _error;
  bool _taking = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    try {
      final cameras = await _loadCameras();
      if (cameras.isEmpty) {
        _fail('This device does not have a camera we can use.');
        return;
      }
      final camera = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      final controller = CameraController(
        camera,
        kIsWeb ? ResolutionPreset.medium : ResolutionPreset.high,
        enableAudio: false,
      );
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() => _controller = controller);
    } on CameraException catch (e) {
      final denied = e.code.toLowerCase().contains('denied');
      _fail(
        denied
            ? 'Camera access was denied. Allow camera access for this app '
                  'in your settings, then try again.'
            : 'The camera could not start. Please try again.',
      );
    } catch (_) {
      _fail('The camera could not start. Please try again.');
    }
  }

  void _fail(String message) {
    if (mounted) setState(() => _error = message);
  }

  Future<void> _take() async {
    final controller = _controller;
    if (controller == null || _taking) return;
    setState(() => _taking = true);
    try {
      final photo = await controller.takePicture();
      final bytes = await photo.readAsBytes();
      if (mounted) Navigator.of(context).pop(bytes);
    } catch (_) {
      if (mounted) {
        setState(() => _taking = false);
        _fail('Could not take the photo. Please try again.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text('Photograph the date'),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            key: const Key('date_camera_use_fridge'),
            tooltip: 'Use the fridge camera instead',
            icon: const Icon(Icons.kitchen_outlined),
            onPressed: () => Navigator.of(context).pop(kUseFridgeCamera),
          ),
        ],
      ),
      body: _error != null
          ? _Message(text: _error!)
          : controller == null
          ? const Center(child: CircularProgressIndicator())
          : Stack(
              fit: StackFit.expand,
              children: [
                Center(child: CameraPreview(controller)),
                const _DateFrame(),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 32,
                  child: Center(
                    child: Semantics(
                      button: true,
                      label: 'Take a photo of the date',
                      child: GestureDetector(
                        key: const Key('date_camera_shutter'),
                        onTap: _take,
                        child: Container(
                          width: 76,
                          height: 76,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _taking ? Colors.white54 : Colors.white,
                            border: Border.all(
                              color: const Color(0xFF12A45C),
                              width: 5,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

/// A framed target plus a hint, drawn over the camera preview.
class _DateFrame extends StatelessWidget {
  const _DateFrame();

  @override
  Widget build(BuildContext context) {
    return const IgnorePointer(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _Frame(),
          SizedBox(height: 20),
          Text(
            'Hold the printed date inside the box',
            style: TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _Frame extends StatelessWidget {
  const _Frame();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 280,
      height: 120,
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFF12A45C), width: 3),
        borderRadius: BorderRadius.circular(16),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.no_photography_outlined,
              size: 56,
              color: Colors.white70,
            ),
            const SizedBox(height: 16),
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 15),
            ),
          ],
        ),
      ),
    );
  }
}
