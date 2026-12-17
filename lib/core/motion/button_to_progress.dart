import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// A button which turns into a progress indicator while it works.
///
/// A normal button tells the user that the tap was received, but not that
/// the app is still busy with it. This button keeps its place in the layout
/// and shows the progress **inside** itself: the label slides away and a
/// small ring takes its place, so the eye stays where the button was and
/// the page does not jump.
class ButtonToProgress extends StatelessWidget {
  /// The text of the button.
  final String label;

  /// Called when the button is pressed.
  final VoidCallback? onPressed;

  /// Whether the work is running.
  final bool loading;

  /// The content of the button while it is idle.
  ///
  /// When it is not given, the label and the [icon] are used.
  final Widget? idleChild;

  /// The icon in front of the text.
  final IconData? icon;

  /// The width of the button — the full width of the parent when it is not
  /// given.
  final double? width;

  /// The colour of the text and of the ring.
  final Color? foregroundColor;

  /// The colour of the button itself.
  final Color? backgroundColor;

  /// The height of the button.
  final double height;

  /// The text the screen reader reads while the button is busy.
  final String? loadingLabel;

  /// Builds the button around its content.
  ///
  /// It is given the content of the button and the callback which has to
  /// be called when the button is pressed. When it is not given, a plain
  /// filled button is built.
  ///
  /// This is what lets the button keep the style of the app — an elevated
  /// button, an outlined one — and still get the movement.
  final Widget Function(
    BuildContext context,
    Widget content,
    VoidCallback? onPressed,
  )? buttonBuilder;

  const ButtonToProgress({
    required this.label,
    this.onPressed,
    this.loading = false,
    this.idleChild,
    this.icon,
    this.width,
    this.foregroundColor,
    this.backgroundColor,
    this.height = 48,
    this.loadingLabel,
    this.buttonBuilder,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final enabled = onPressed != null && !loading;
    final foreground = foregroundColor ?? scheme.onPrimary;

    // Without movement the button simply changes its content — the fade
    // and the change of the width are skipped.
    final allowed = motionAllowed(context);

    final content = AnimatedSwitcher(
      duration: allowed ? quickMotion : Duration.zero,
      switchInCurve: softEase,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.8, end: 1).animate(animation),
          child: child,
        ),
      ),
      child: loading
          ? SizedBox(
              key: const ValueKey('the-progress'),
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2.4,
                color: foreground,
              ),
            )
          : KeyedSubtree(
              key: const ValueKey('the-label'),
              child: idleChild ??
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (icon != null) ...[
                          Icon(icon, size: 18, color: foreground),
                          const SizedBox(width: 8),
                        ],
                        Flexible(
                          child: Text(
                            label,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelLarge
                                ?.copyWith(color: foreground),
                          ),
                        ),
                      ],
                    ),
                  ),
            ),
    );

    final builder = buttonBuilder;
    if (builder != null) {
      return builder(context, content, enabled ? onPressed : null);
    }

    return Semantics(
      button: true,
      enabled: enabled,
      label: loading ? (loadingLabel ?? label) : label,
      child: AnimatedContainer(
        duration: allowed ? calmMotion : Duration.zero,
        curve: softEase,
        width: loading ? (width ?? 56) : width,
        height: height,
        decoration: BoxDecoration(
          color: backgroundColor ?? scheme.primary,
          borderRadius: BorderRadius.circular(12),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: enabled ? onPressed : null,
            splashColor: foreground.withValues(alpha: 0.16),
            highlightColor: Colors.transparent,
            child: Center(child: content),
          ),
        ),
      ),
    );
  }
}
