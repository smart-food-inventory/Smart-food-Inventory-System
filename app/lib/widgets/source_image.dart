import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../utils/item_photo.dart';

/// A picture from [src]: `Image.memory` for a data URI (the leftovers
/// photos), `Image.network` for anything else (Open Food Facts photos).
///
/// [placeholder] is shown while it loads and if it fails.
class SourceImage extends StatefulWidget {
  const SourceImage({
    super.key,
    required this.src,
    required this.width,
    required this.height,
    required this.placeholder,
    this.fit = BoxFit.cover,
  });

  final String src;
  final double width;
  final double height;
  final Widget placeholder;
  final BoxFit fit;

  @override
  State<SourceImage> createState() => _SourceImageState();
}

class _SourceImageState extends State<SourceImage> {
  // Decoded once, so a rebuild does not make Flutter decode it again.
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _bytes = bytesFromDataUri(widget.src);
  }

  @override
  void didUpdateWidget(SourceImage old) {
    super.didUpdateWidget(old);
    if (old.src != widget.src) _bytes = bytesFromDataUri(widget.src);
  }

  @override
  Widget build(BuildContext context) {
    final placeholder = widget.placeholder;
    Widget show(BuildContext _, Widget child, int? frame, bool sync) =>
        frame == null && !sync ? placeholder : child;

    final bytes = _bytes;
    if (bytes != null) {
      return Image.memory(
        bytes,
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        gaplessPlayback: true,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => placeholder,
        frameBuilder: show,
      );
    }
    // A data URI that would not decode has nothing to fetch.
    if (isDataUri(widget.src)) return placeholder;
    return Image.network(
      widget.src,
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => placeholder,
      frameBuilder: show,
    );
  }
}
