import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// A card which **tilts with the speed of the finger**.
///
/// The card does not follow the finger — that would be too much. It only
/// leans into the direction of the movement, and the faster the finger
/// moves, the stronger the lean. When the finger stops, the card settles
/// back.
///
/// The tilt is a small rotation in space, not a flat squash, so the card
/// looks like a real object being pushed.
class VelocityTilt extends StatefulWidget {
  /// The content which is tilted.
  final Widget child;

  /// The biggest tilt, in degrees.
  final double maxTilt;

  /// How much of the speed of the finger becomes a tilt.
  final double factor;

  const VelocityTilt({
    required this.child,
    this.maxTilt = 9,
    this.factor = 0.035,
    super.key,
  });

  @override
  State<VelocityTilt> createState() => _VelocityTiltState();
}

class _VelocityTiltState extends State<VelocityTilt>
    with SingleTickerProviderStateMixin {
  late final AnimationController _settle;

  /// The tilt which is shown at the moment.
  Offset _tilt = Offset.zero;

  /// The tilt the card had when it started to settle back.
  Offset _from = Offset.zero;

  VelocityTracker? _tracker;

  @override
  void initState() {
    super.initState();
    _settle = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _tilt = Offset.zero;
        }
      });
  }

  @override
  void dispose() {
    _settle.stop();
    _settle.dispose();
    super.dispose();
  }

  void _onMove(PointerMoveEvent event) {
    if (!motionAllowed(context)) return;

    _settle.stop();
    _tracker ??= VelocityTracker.withKind(event.kind);
    _tracker!.addPosition(event.timeStamp, event.position);

    final speed = _tracker!.getVelocity().pixelsPerSecond;
    setState(() {
      _tilt = Offset(
        (speed.dx * widget.factor).clamp(-widget.maxTilt, widget.maxTilt),
        (-speed.dy * widget.factor).clamp(-widget.maxTilt, widget.maxTilt),
      );
    });
  }

  void _onRelease() {
    _tracker = null;
    _from = _tilt;
    _settle.forward(from: 0);
  }

  Widget _tilted(Widget child, Offset tilt) {
    final matrix = Matrix4.identity()
      ..setEntry(3, 2, 0.0012)
      ..rotateX(tilt.dy * math.pi / 180)
      ..rotateY(tilt.dx * math.pi / 180);

    return Transform(
      transform: matrix,
      alignment: Alignment.center,
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      // The card has to feel the pointer even when the child does not
      // paint anything, so the region takes the pointer itself.
      behavior: HitTestBehavior.translucent,
      onPointerMove: _onMove,
      onPointerUp: (_) => _onRelease(),
      onPointerCancel: (_) => _onRelease(),
      child: AnimatedBuilder(
        animation: _settle,
        builder: (context, child) {
          final tilt = _settle.isAnimating
              ? Offset.lerp(
                  _from,
                  Offset.zero,
                  softEase.transform(_settle.value),
                )!
              : _tilt;
          return _tilted(child!, tilt);
        },
        child: widget.child,
      ),
    );
  }
}
