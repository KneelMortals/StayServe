import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// A switch which **squashes** while it is pressed.
///
/// The switch of iOS does not only slide its knob — it flattens the knob a
/// little while the finger is on it and springs back when the finger leaves.
/// This widget does the same with the whole pill: pressing it makes the pill
/// wider and lower, releasing it lets it spring back.
///
/// The knob still slides, the value still changes on the tap, and the widget
/// behaves like a normal switch for the screen reader and for the keyboard.
class SquashToggle extends StatefulWidget {
  /// The current state of the switch.
  final bool value;

  /// Called with the new state when the user taps the switch.
  ///
  /// A `null` callback makes the switch read-only.
  final ValueChanged<bool>? onChanged;

  /// The name of the switch for the screen reader.
  final String? semanticLabel;

  const SquashToggle({
    required this.value,
    this.onChanged,
    this.semanticLabel,
    super.key,
  });

  @override
  State<SquashToggle> createState() => _SquashToggleState();
}

class _SquashToggleState extends State<SquashToggle>
    with TickerProviderStateMixin {
  late final AnimationController _knob;
  late final AnimationController _squash;

  @override
  void initState() {
    super.initState();
    _knob = AnimationController(
      vsync: this,
      duration: quickMotion,
      value: widget.value ? 1 : 0,
    );
    _squash = AnimationController(
      vsync: this,
      duration: quickMotion,
      value: 0,
    );
  }

  @override
  void didUpdateWidget(covariant SquashToggle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value) {
      if (motionAllowed(context)) {
        _knob.animateTo(
          widget.value ? 1 : 0,
          duration: quickMotion,
          curve: softEase,
        );
      } else {
        _knob.value = widget.value ? 1 : 0;
      }
    }
  }

  @override
  void dispose() {
    _knob.stop();
    _squash.stop();
    _knob.dispose();
    _squash.dispose();
    super.dispose();
  }

  void _toggle() {
    final onChanged = widget.onChanged;
    if (onChanged == null) return;
    onChanged(!widget.value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final enabled = widget.onChanged != null;

    const double width = 52;
    const double height = 32;
    const double knobSize = 26;
    const double padding = 3;

    return Semantics(
      toggled: widget.value,
      enabled: enabled,
      label: widget.semanticLabel,
      button: true,
      onTap: enabled ? _toggle : null,
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: enabled ? _toggle : null,
          onTapDown: enabled ? (_) => _squash.forward() : null,
          onTapUp: enabled ? (_) => _squash.reverse() : null,
          onTapCancel: enabled ? () => _squash.reverse() : null,
          child: AnimatedBuilder(
            animation: Listenable.merge([_knob, _squash]),
            builder: (context, child) {
              final squash = Curves.easeOut.transform(_squash.value);
              // The pill is squashed while it is pressed: a little wider and
              // a little lower.
              final scaleX = 1 + 0.06 * squash;
              final scaleY = 1 - 0.12 * squash;

              return Transform.scale(
                scaleX: scaleX,
                scaleY: scaleY,
                child: SizedBox(
                  width: width,
                  height: height,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: widget.value
                          ? scheme.primary
                          : scheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(height / 2),
                      border: widget.value
                          ? null
                          : Border.all(color: scheme.outlineVariant),
                    ),
                    child: Stack(
                      children: [
                        AnimatedAlign(
                          duration: quickMotion,
                          curve: softEase,
                          alignment: widget.value
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: Padding(
                            padding: const EdgeInsets.all(padding),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: widget.value
                                    ? scheme.onPrimary
                                    : scheme.outline,
                                shape: BoxShape.circle,
                              ),
                              child: const SizedBox(
                                width: knobSize,
                                height: knobSize,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
