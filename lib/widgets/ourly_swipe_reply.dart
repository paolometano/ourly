import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

class OurlySwipeReply extends StatefulWidget {
  const OurlySwipeReply({
    super.key,
    required this.replyOnRightSwipe,
    required this.onReply,
    required this.child,
    this.onLongPress,
  });

  static const activationThreshold = 72.0;

  final bool replyOnRightSwipe;
  final VoidCallback onReply;
  final VoidCallback? onLongPress;
  final Widget child;

  @override
  State<OurlySwipeReply> createState() => _OurlySwipeReplyState();
}

class _OurlySwipeReplyState extends State<OurlySwipeReply>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spring = AnimationController.unbounded(
    vsync: this,
  )..addListener(_syncTranslation);
  double _translation = 0;
  double _dragDistance = 0;
  bool _dragging = false;
  bool _thresholdFeedbackSent = false;

  void _syncTranslation() {
    if (mounted) setState(() => _translation = _spring.value);
  }

  void _startDrag(DragStartDetails _) {
    _spring.stop();
    _dragDistance = 0;
    _dragging = true;
    _thresholdFeedbackSent = false;
  }

  void _updateDrag(DragUpdateDetails details) {
    _dragDistance += details.delta.dx;
    final matchesDirection = widget.replyOnRightSwipe
        ? _dragDistance > 0
        : _dragDistance < 0;
    if (!matchesDirection) {
      _translation = 0;
      setState(() {});
      return;
    }

    final distance = _dragDistance.abs();
    _translation = (widget.replyOnRightSwipe ? 1 : -1) *
        math.min(distance * .55, 78);
    if (distance >= OurlySwipeReply.activationThreshold &&
        !_thresholdFeedbackSent) {
      _thresholdFeedbackSent = true;
      unawaited(HapticFeedback.selectionClick());
    }
    setState(() {});
  }

  void _finishDrag(DragEndDetails details) {
    final shouldReply =
        _dragDistance.abs() >= OurlySwipeReply.activationThreshold &&
        (widget.replyOnRightSwipe ? _dragDistance > 0 : _dragDistance < 0);
    _dragging = false;
    if (shouldReply) widget.onReply();
    _returnToOrigin((details.primaryVelocity ?? 0) * .3);
  }

  void _cancelDrag() {
    _dragging = false;
    _returnToOrigin(0);
  }

  void _returnToOrigin(double velocity) {
    _spring
      ..stop()
      ..value = _translation;
    _spring.animateWith(
      SpringSimulation(
        const SpringDescription(mass: 1, stiffness: 360, damping: 30),
        _translation,
        0,
        velocity,
      ),
    );
  }

  @override
  void dispose() {
    _spring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final matchesDirection = widget.replyOnRightSwipe
        ? _dragDistance > 0
        : _dragDistance < 0;
    final progress = _dragging && matchesDirection
        ? (_dragDistance.abs() / OurlySwipeReply.activationThreshold)
              .clamp(0.0, 1.0)
        : 0.0;
    final iconAlignment = widget.replyOnRightSwipe
        ? Alignment.centerLeft
        : Alignment.centerRight;
    final iconPadding = widget.replyOnRightSwipe
        ? const EdgeInsets.only(left: 20)
        : const EdgeInsets.only(right: 20);

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPress: widget.onLongPress,
      onHorizontalDragStart: _startDrag,
      onHorizontalDragUpdate: _updateDrag,
      onHorizontalDragEnd: _finishDrag,
      onHorizontalDragCancel: _cancelDrag,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Align(
            alignment: iconAlignment,
            child: Padding(
              padding: iconPadding,
              child: Opacity(
                opacity: progress,
                child: Transform.scale(
                  scale: .72 + .28 * progress,
                  child: Icon(
                    Icons.reply_rounded,
                    color: primary,
                    size: 25,
                  ),
                ),
              ),
            ),
          ),
          Align(
            alignment: widget.replyOnRightSwipe
                ? Alignment.centerLeft
                : Alignment.centerRight,
            child: Transform.translate(
              offset: Offset(_translation, 0),
              child: widget.child,
            ),
          ),
        ],
      ),
    );
  }
}
