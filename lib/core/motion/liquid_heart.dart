import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// A heart which fills with a **liquid** when it is tapped.
///
/// The heart is not simply painted red when it is liked — the liquid rises
/// into it and the surface of the liquid moves while it rises. The motion
/// stops when the liquid has come to rest, so the widget never burns a
/// frame of the computer for nothing.
class LiquidHeart extends StatefulWidget {
  /// Whether the heart is full.
  final bool filled;

  /// Called with the new state when the heart is tapped.
  final ValueChanged<bool>? onChanged;

  /// The width and the height of the heart.
  final double size;

  /// The colour of the outline of the heart.
  final Color? color;

  /// The colour of the liquid.
  final Color? liquidColor;

  /// The name of the heart for the screen reader.
  final String? semanticLabel;

  const LiquidHeart({
    this.filled = false,
    this.onChanged,
    this.size = 32,
    this.color,
    this.liquidColor,
    this.semanticLabel,
    super.key,
  });

  @override
  State<LiquidHeart> createState() => _LiquidHeartState();
}

class _LiquidHeartState extends State<LiquidHeart>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fill;

  @override
  void initState() {
    super.initState();
    _fill = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
      value: widget.filled ? 1 : 0,
    );
  }

  @override
  void didUpdateWidget(covariant LiquidHeart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.filled == oldWidget.filled) return;
    if (motionAllowed(context)) {
      _fill.animateTo(
        widget.filled ? 1 : 0,
        duration: const Duration(milliseconds: 900),
        curve: softEase,
      );
    } else {
      _fill.value = widget.filled ? 1 : 0;
    }
  }

  @override
  void dispose() {
    _fill.stop();
    _fill.dispose();
    super.dispose();
  }

  void _toggle() {
    final onChanged = widget.onChanged;
    if (onChanged == null) return;
    onChanged(!widget.filled);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final outline = widget.color ?? scheme.onSurfaceVariant;
    final liquid = widget.liquidColor ?? scheme.error;

    return Semantics(
      button: true,
      toggled: widget.filled,
      label: widget.semanticLabel ?? 'Like',
      onTap: widget.onChanged == null ? null : _toggle,
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: _toggle,
          behavior: HitTestBehavior.opaque,
          child: AnimatedBuilder(
            animation: _fill,
            builder: (context, _) {
              final level = _fill.value;
              return CustomPaint(
                size: Size.square(widget.size),
                painter: _LiquidHeartPainter(
                  level: level,
                  phase: level * math.pi * 2,
                  outline: outline,
                  liquid: liquid,
                  empty: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Draws the heart and the liquid inside it.
class _LiquidHeartPainter extends CustomPainter {
  final double level;
  final double phase;
  final Color outline;
  final Color liquid;
  final Color empty;

  const _LiquidHeartPainter({
    required this.level,
    required this.phase,
    required this.outline,
    required this.liquid,
    required this.empty,
  });

  /// The shape of a heart.
  Path _heart(Size size) {
    final w = size.width;
    final h = size.height;
    return Path()
      ..moveTo(w * 0.5, h * 0.94)
      ..cubicTo(w * 0.06, h * 0.62, w * 0.03, h * 0.28, w * 0.22, h * 0.16)
      ..cubicTo(w * 0.36, h * 0.07, w * 0.47, h * 0.15, w * 0.5, h * 0.27)
      ..cubicTo(w * 0.53, h * 0.15, w * 0.64, h * 0.07, w * 0.78, h * 0.16)
      ..cubicTo(w * 0.97, h * 0.28, w * 0.94, h * 0.62, w * 0.5, h * 0.94)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final heart = _heart(size);

    // The empty heart behind the liquid.
    canvas.drawPath(heart, Paint()..color = empty);

    if (level > 0.001) {
      final top = size.height * (1 - level);
      final wave = size.height * 0.035;

      final liquidPath = Path()..moveTo(0, top);
      for (var x = 0.0; x <= size.width; x += 2) {
        final y = top +
            math.sin((x / size.width * math.pi * 2) + phase) * wave;
        liquidPath.lineTo(x, y);
      }
      liquidPath
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close();

      canvas.save();
      canvas.clipPath(heart);
      canvas.drawPath(liquidPath, Paint()..color = liquid);
      // A little light on the surface of the liquid.
      canvas.drawPath(
        liquidPath,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.12)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
      canvas.restore();
    }

    canvas.drawPath(
      heart,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeJoin = StrokeJoin.round
        ..color = outline,
    );
  }

  @override
  bool shouldRepaint(covariant _LiquidHeartPainter oldDelegate) {
    return oldDelegate.level != level ||
        oldDelegate.phase != phase ||
        oldDelegate.outline != outline ||
        oldDelegate.liquid != liquid ||
        oldDelegate.empty != empty;
  }
}
