import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// A placeholder which is **handed over** to the real content.
///
/// While the content is loading, a shimmering placeholder stands in its
/// place. When the content arrives, the placeholder does not vanish at
/// once — it hands the place over: it fades out while the content fades
/// in, so there is neither a flash of empty space nor a jump in the layout.
///
/// The light of the placeholder only moves while the content is loading;
/// once the content is there, the placeholder rests and waits to be hidden.
class SkeletonHandoff extends StatefulWidget {
  /// The real content.
  final Widget child;

  /// Whether the content is still loading.
  final bool loading;

  /// The placeholder — a plain grey block when it is not given.
  final Widget? skeleton;

  /// The height of the default placeholder.
  final double placeholderHeight;

  /// The number of lines of the default placeholder.
  final int placeholderLines;

  const SkeletonHandoff({
    required this.child,
    required this.loading,
    this.skeleton,
    this.placeholderHeight = 16,
    this.placeholderLines = 1,
    super.key,
  });

  @override
  State<SkeletonHandoff> createState() => _SkeletonHandoffState();
}

class _SkeletonHandoffState extends State<SkeletonHandoff>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shimmer;

  @override
  void initState() {
    super.initState();
    _shimmer = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncShimmer();
  }

  @override
  void didUpdateWidget(covariant SkeletonHandoff oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.loading == oldWidget.loading) return;
    _syncShimmer();
  }

  /// The light only moves while the content is loading — and only when the
  /// system allows the movement.
  ///
  /// Without the movement the placeholder is a quiet grey block, which is
  /// the same thing a screen reader and a user with a motion sensitivity
  /// need.
  void _syncShimmer() {
    if (widget.loading && motionAllowed(context)) {
      if (!_shimmer.isAnimating) _shimmer.repeat();
    } else {
      // The light rests as soon as the content is there.
      _shimmer.stop();
    }
  }

  @override
  void dispose() {
    // The shimmer runs for ever, so it has to be stopped before it is
    // thrown away — otherwise the scheduler still holds its frame.
    _shimmer.stop();
    _shimmer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final placeholder = widget.skeleton ??
        _SkeletonBlock(
          height: widget.placeholderHeight,
          lines: widget.placeholderLines,
        );

    // Without movement the two parts simply change their place.
    final allowed = motionAllowed(context);

    return Stack(
      children: [
        // The placeholder fades out while the content fades in — the two
        // share the same place, so the layout never jumps.
        AnimatedOpacity(
          opacity: widget.loading ? 1 : 0,
          duration: allowed ? calmMotion : Duration.zero,
          curve: softEase,
          child: IgnorePointer(
            ignoring: !widget.loading,
            child: _Shimmer(
              animation: _shimmer,
              child: placeholder,
            ),
          ),
        ),
        AnimatedOpacity(
          opacity: widget.loading ? 0 : 1,
          duration: allowed ? calmMotion : Duration.zero,
          curve: softEase,
          child: IgnorePointer(
            ignoring: widget.loading,
            child: widget.child,
          ),
        ),
      ],
    );
  }
}

/// The placeholder of [SkeletonHandoff] when no other one is given.
class _SkeletonBlock extends StatelessWidget {
  final double height;
  final int lines;

  const _SkeletonBlock({required this.height, required this.lines});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < lines; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          FractionallySizedBox(
            widthFactor: i == lines - 1 ? 0.55 : 1,
            child: Container(
              height: height,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// The shimmering light which moves over the placeholder.
class _Shimmer extends StatelessWidget {
  final Animation<double> animation;
  final Widget child;

  const _Shimmer({required this.animation, required this.child});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final base = scheme.surfaceContainerHighest;
    final shine = Color.lerp(base, scheme.surface, 0.75)!;

    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        return ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (bounds) {
            final dx = bounds.width * (animation.value * 2 - 1);
            return LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [base, shine, base],
              stops: const [0.0, 0.5, 1.0],
              transform: _SlideGradient(dx),
            ).createShader(bounds);
          },
          child: child,
        );
      },
      child: child,
    );
  }
}

/// Moves the gradient of the shimmer over the placeholder.
class _SlideGradient extends GradientTransform {
  const _SlideGradient(this.dx);

  final double dx;

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) {
    return Matrix4.translationValues(dx, 0, 0);
  }
}
