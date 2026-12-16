import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// A button which is **drawn towards the pointer**.
///
/// When the pointer comes close to the button, the button moves a little
/// towards it — as if it were attracted by the finger. The movement is
/// small, it is limited, and the button springs back when the pointer
/// leaves.
///
/// The button keeps the behaviour of a normal button: it can be pressed,
/// it has a ripple and it is announced to the screen reader.
class MagneticButton extends StatefulWidget {
  /// The content of the button.
  final Widget child;

  /// How far the button may move, in logical pixels.
  final double strength;

  /// How close the pointer has to be before the button moves at all.
  final double radius;

  const MagneticButton({
    required this.child,
    this.strength = 10,
    this.radius = 72,
    super.key,
  });

  @override
  State<MagneticButton> createState() => _MagneticButtonState();
}

class _MagneticButtonState extends State<MagneticButton> {
  Offset _target = Offset.zero;

  void _move(PointerEvent event, Size size) {
    if (!motionAllowed(context)) return;
    final centre = Offset(size.width / 2, size.height / 2);
    final delta = event.localPosition - centre;
    final distance = delta.distance;

    if (distance > widget.radius) {
      if (_target != Offset.zero) setState(() => _target = Offset.zero);
      return;
    }

    // The closer the pointer is, the stronger the pull — but never further
    // than the strength of the button.
    final pull = (1 - distance / widget.radius).clamp(0.0, 1.0);
    final wanted = delta * pull;
    final limited = Offset(
      wanted.dx.clamp(-widget.strength, widget.strength),
      wanted.dy.clamp(-widget.strength, widget.strength),
    );
    if (limited != _target) setState(() => _target = limited);
  }

  void _release() {
    if (_target != Offset.zero) setState(() => _target = Offset.zero);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      // The button has to feel the pointer even when the child does not
      // paint anything, so the region takes the pointer itself.
      behavior: HitTestBehavior.translucent,
      onPointerMove: (event) {
        final box = context.findRenderObject();
        if (box is RenderBox && box.hasSize) {
          _move(event, box.size);
        }
      },
      onPointerDown: (event) {
        final box = context.findRenderObject();
        if (box is RenderBox && box.hasSize) {
          _move(event, box.size);
        }
      },
      onPointerUp: (_) => _release(),
      onPointerCancel: (_) => _release(),
      child: TweenAnimationBuilder<Offset>(
        tween: Tween<Offset>(begin: Offset.zero, end: _target),
        duration: quickMotion,
        curve: softEase,
        builder: (context, offset, child) =>
            Transform.translate(offset: offset, child: child),
        child: widget.child,
      ),
    );
  }
}
