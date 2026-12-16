import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// A button which only acts when it is **held**.
///
/// Some actions cannot be undone — deleting an account, cancelling a
/// booking, removing a member. A tap is too easy to do by accident, so the
/// button asks for a deliberate press: a thin line fills up while the finger
/// rests on it, and the action fires when the line is full.
///
/// Letting go before the line is full cancels the action and the line
/// empties again.
class HoldToConfirmButton extends StatefulWidget {
  /// The text on the button.
  final String label;

  /// The icon in front of the text.
  final IconData? icon;

  /// How long the button has to be held.
  final Duration duration;

  /// Called when the button was held long enough.
  final VoidCallback? onConfirmed;

  /// Whether the action is destructive — the button is then red.
  final bool destructive;

  /// The text the screen reader reads instead of the label.
  final String? semanticHint;

  const HoldToConfirmButton({
    required this.label,
    this.icon,
    this.duration = const Duration(milliseconds: 1400),
    this.onConfirmed,
    this.destructive = false,
    this.semanticHint,
    super.key,
  });

  @override
  State<HoldToConfirmButton> createState() => _HoldToConfirmButtonState();
}

class _HoldToConfirmButtonState extends State<HoldToConfirmButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _progress;

  @override
  void initState() {
    super.initState();
    _progress = AnimationController(vsync: this, duration: widget.duration);
    _progress.addStatusListener(_onStatus);
  }

  void _onStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    final onConfirmed = widget.onConfirmed;
    if (onConfirmed == null) return;
    HapticFeedback.mediumImpact();
    onConfirmed();
    // The line empties itself, so the button can be used again.
    _progress.reset();
  }

  @override
  void dispose() {
    _progress.stop();
    _progress
      ..removeStatusListener(_onStatus)
      ..dispose();
    super.dispose();
  }

  void _start() {
    if (widget.onConfirmed == null) return;
    if (!motionAllowed(context)) {
      // Without motion the button cannot fill up, so it acts at once.
      widget.onConfirmed!();
      return;
    }
    _progress.forward();
  }

  void _cancel() {
    if (_progress.status == AnimationStatus.completed) return;
    _progress.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final enabled = widget.onConfirmed != null;

    final base = widget.destructive ? scheme.error : scheme.primary;
    final onBase = widget.destructive ? scheme.onError : scheme.onPrimary;

    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      hint: widget.semanticHint ?? 'Press and hold to confirm',
      child: ExcludeSemantics(
        child: GestureDetector(
          onTapDown: enabled ? (_) => _start() : null,
          onTapUp: enabled ? (_) => _cancel() : null,
          onTapCancel: enabled ? _cancel : null,
          child: AnimatedBuilder(
            animation: _progress,
            builder: (context, child) {
              return Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: base,
                  borderRadius: BorderRadius.circular(12),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  children: [
                    // The line which fills up while the button is held.
                    FractionallySizedBox(
                      widthFactor: _progress.value,
                      child: Container(
                        color: onBase.withValues(alpha: 0.22),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (widget.icon != null) ...[
                            Icon(widget.icon, size: 18, color: onBase),
                            const SizedBox(width: 8),
                          ],
                          Flexible(
                            child: Text(
                              widget.label,
                              style: theme.textTheme.labelLarge
                                  ?.copyWith(color: onBase),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
