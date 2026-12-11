import 'dart:async';

import 'package:flutter/material.dart';

/// Fit photos to the available viewport and support touch-friendly zooming.
class OurlyPhotoViewport extends StatefulWidget {
  const OurlyPhotoViewport({
    super.key,
    required this.image,
    this.onTap,
  });
  final ImageProvider image;
  final VoidCallback? onTap;

  @override
  State<OurlyPhotoViewport> createState() => _OurlyPhotoViewportState();
}

class _OurlyPhotoViewportState extends State<OurlyPhotoViewport> {
  final _transformationController = TransformationController();
  final Set<int> _activePointers = {};
  Offset? _pointerStart, _lastTapPosition;
  Duration? _pointerStartTime, _lastTapTime;
  bool _pointerMoved = false, _multiTouch = false;
  Timer? _pendingTap;

  @override
  void dispose() {
    _pendingTap?.cancel();
    _transformationController.dispose();
    super.dispose();
  }

  void _toggleZoom(Offset position) {
    final isZoomed = _transformationController.value.getMaxScaleOnAxis() > 1;
    if (isZoomed) {
      _transformationController.value = Matrix4.identity();
      return;
    }
    final scale = 2.5;
    final x = position.dx;
    final y = position.dy;
    _transformationController.value = Matrix4.identity()
      ..setEntry(0, 0, scale)
      ..setEntry(1, 1, scale)
      ..setEntry(2, 2, scale)
      ..setEntry(0, 3, x * (1 - scale))
      ..setEntry(1, 3, y * (1 - scale));
  }

  void _pointerDown(PointerDownEvent event) {
    if (_activePointers.isEmpty) {
      _pointerStart = event.localPosition;
      _pointerStartTime = event.timeStamp;
      _pointerMoved = false;
      _multiTouch = false;
    } else {
      _multiTouch = true;
    }
    _activePointers.add(event.pointer);
  }

  void _pointerMove(PointerMoveEvent event) {
    if (_pointerStart != null &&
        (event.localPosition - _pointerStart!).distance > 18) {
      _pointerMoved = true;
    }
  }

  void _pointerUp(PointerUpEvent event) {
    _activePointers.remove(event.pointer);
    if (_activePointers.isNotEmpty) return;
    final startTime = _pointerStartTime;
    final elapsed = startTime == null ? null : event.timeStamp - startTime;
    if (!_multiTouch &&
        !_pointerMoved &&
        elapsed != null &&
        elapsed < const Duration(milliseconds: 300)) {
      final lastTapTime = _lastTapTime;
      final lastTapPosition = _lastTapPosition;
      if (lastTapTime != null &&
          event.timeStamp - lastTapTime < const Duration(milliseconds: 300) &&
          lastTapPosition != null &&
          (event.localPosition - lastTapPosition).distance < 50) {
        _pendingTap?.cancel();
        _toggleZoom(event.localPosition);
        _lastTapTime = null;
        _lastTapPosition = null;
      } else {
        _pendingTap?.cancel();
        if (widget.onTap != null) {
          _pendingTap = Timer(const Duration(milliseconds: 300), () {
            if (mounted) widget.onTap?.call();
          });
        }
        _lastTapTime = event.timeStamp;
        _lastTapPosition = event.localPosition;
      }
    } else {
      _pendingTap?.cancel();
      _lastTapTime = null;
      _lastTapPosition = null;
    }
    _pointerStart = null;
    _pointerStartTime = null;
    _pointerMoved = false;
    _multiTouch = false;
  }

  void _pointerCancel(PointerCancelEvent event) {
    _activePointers.remove(event.pointer);
    _pendingTap?.cancel();
    _lastTapTime = null;
    _lastTapPosition = null;
    _pointerStart = null;
    _pointerStartTime = null;
    _pointerMoved = false;
    _multiTouch = false;
  }

  @override
  Widget build(BuildContext context) => SizedBox.expand(
    child: LayoutBuilder(
      builder: (context, constraints) => Listener(
        onPointerDown: _pointerDown,
        onPointerMove: _pointerMove,
        onPointerUp: _pointerUp,
        onPointerCancel: _pointerCancel,
        child: InteractiveViewer(
          transformationController: _transformationController,
          minScale: 1,
          maxScale: 5,
          child: SizedBox(
            width: constraints.maxWidth,
            height: constraints.maxHeight,
            child: Image(
              image: widget.image,
              fit: BoxFit.contain,
              alignment: Alignment.center,
              loadingBuilder: (_, child, progress) => progress == null
                  ? child
                  : const Center(
                      child: CircularProgressIndicator(color: Colors.white),
                    ),
              errorBuilder: (_, _, _) => const Center(
                child: Icon(
                  Icons.broken_image_outlined,
                  color: Colors.white54,
                  size: 60,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
