import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// One entry of an [OriginAwareMenu].
class OriginMenuItem {
  /// The text of the entry.
  final String label;

  /// The icon in front of the text.
  final IconData? icon;

  /// Called when the entry is tapped.
  final VoidCallback? onTap;

  /// Whether the entry does something irreversible — the text is then red.
  final bool destructive;

  const OriginMenuItem({
    required this.label,
    this.icon,
    this.onTap,
    this.destructive = false,
  });
}

/// A menu which opens **out of the button which opened it**.
///
/// A menu which appears in the middle of the screen makes the eye travel.
/// This menu unfolds from the button itself: the surface starts at the
/// button and opens downwards, so the link between the button and the menu
/// stays visible the whole time.
///
/// When the button is near an edge of the screen, the menu hangs on the
/// other side of it instead of leaving the screen.
class OriginAwareMenu extends StatefulWidget {
  /// Builds the button which opens the menu.
  ///
  /// The builder is given the callback which opens and closes the menu.
  final Widget Function(VoidCallback onTap) triggerBuilder;

  /// The entries of the menu.
  final List<OriginMenuItem> items;

  /// The name of the menu for the screen reader.
  final String? semanticLabel;

  /// The distance between the button and the menu.
  final double gap;

  /// The smallest width of the menu.
  final double minWidth;

  /// The biggest width of the menu.
  final double maxWidth;

  /// The biggest height of the menu.
  final double maxHeight;

  /// The height of one entry of the menu.
  final double itemHeight;

  const OriginAwareMenu({
    required this.triggerBuilder,
    required this.items,
    this.semanticLabel,
    this.gap = 6,
    this.minWidth = 180,
    this.maxWidth = 220,
    this.maxHeight = 280,
    this.itemHeight = 44,
    super.key,
  });

  @override
  State<OriginAwareMenu> createState() => _OriginAwareMenuState();
}

class _OriginAwareMenuState extends State<OriginAwareMenu> {
  final OverlayPortalController _portal = OverlayPortalController();
  final GlobalKey _triggerKey = GlobalKey();

  /// The regions of the button and of the menu share this group, so that a
  /// tap on the button is not read as a tap outside of the menu.
  final Object _group = Object();

  bool _open = false;

  /// Where the menu hangs — it is measured when the menu opens.
  Offset _position = Offset.zero;
  Size _size = const Size(180, 44);

  /// The corner of the menu which grows out of the button.
  Alignment _origin = Alignment.topLeft;

  void _toggle() {
    if (_open) {
      _close();
    } else {
      _openMenu();
    }
  }

  void _openMenu() {
    if (_open) return;
    _measure();
    setState(() => _open = true);
    _portal.show();
  }

  void _close() {
    if (!_open) return;
    setState(() => _open = false);
    _portal.hide();
  }

  /// Works out where the menu has to hang.
  ///
  /// The menu is put under the button, with the same left edge. When the
  /// button is near the right edge of the screen, the menu is put to the
  /// left of it instead, and when there is no room below, it opens upwards.
  ///
  /// The edges of the **overlay** are the ones which matter — the menu
  /// lives in the overlay, not in the media query of the screen.
  void _measure() {
    final triggerBox = _triggerKey.currentContext?.findRenderObject();
    if (triggerBox is! RenderBox || !triggerBox.hasSize) return;

    final overlayBox = Overlay.of(context).context.findRenderObject();
    if (overlayBox is! RenderBox || !overlayBox.hasSize) return;

    final rect = triggerBox.localToGlobal(Offset.zero) & triggerBox.size;
    final screen = overlayBox.localToGlobal(Offset.zero) & overlayBox.size;
    const edge = 8.0;

    // The height of the menu is known — every entry has the same height —
    // so the menu can be measured before it is opened.
    final wantedHeight = widget.items.length * widget.itemHeight + 8;
    final height = wantedHeight.clamp(0.0, widget.maxHeight);

    // The menu is never wider than the space it has.
    final wantedWidth = widget.maxWidth.clamp(widget.minWidth, widget.maxWidth);
    final width = wantedWidth.clamp(0.0, screen.width - edge * 2);

    // Below the button is the first choice.
    var top = rect.bottom + widget.gap;
    var opensUpwards = false;
    if (top + height > screen.bottom - edge) {
      final above = rect.top - widget.gap - height;
      if (above >= edge) {
        top = above;
        opensUpwards = true;
      } else {
        top = (screen.bottom - edge - height).clamp(edge, screen.bottom - edge);
      }
    }

    // The menu hangs on the left edge of the button — unless that would
    // leave the screen.
    var left = rect.left;
    var alignedRight = false;
    if (left + width > screen.right - edge) {
      left = rect.right - width;
      alignedRight = true;
    }
    left = left.clamp(
      edge,
      (screen.right - edge - width).clamp(edge, screen.right),
    );

    _position = Offset(left, top);
    _size = Size(width, height);
    _origin = Alignment(alignedRight ? 1 : -1, opensUpwards ? 1 : -1);
  }

  @override
  Widget build(BuildContext context) {
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (context) {
        // The overlay hands its children the full width of the screen, so
        // the menu is placed with a Positioned — it is only as big as it
        // wants to be and it sits where the button is.
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: _position.dx,
              top: _position.dy,
              child: TapRegion(
                groupId: _group,
                onTapOutside: (_) => _close(),
                child: SizedBox(
                  width: _size.width,
                  height: _size.height,
                  child: _OriginMenuSurface(
                    items: widget.items,
                    itemHeight: widget.itemHeight,
                    origin: _origin,
                    onDismiss: _close,
                  ),
                ),
              ),
            ),
          ],
        );
      },
      child: KeyedSubtree(
        key: _triggerKey,
        child: TapRegion(
          groupId: _group,
          child: Semantics(
            label: widget.semanticLabel,
            button: true,
            expanded: _open,
            child: widget.triggerBuilder(_toggle),
          ),
        ),
      ),
    );
  }
}

/// The surface of the menu which unfolds out of the button.
class _OriginMenuSurface extends StatelessWidget {
  final List<OriginMenuItem> items;
  final double itemHeight;
  final Alignment origin;
  final VoidCallback onDismiss;

  const _OriginMenuSurface({
    required this.items,
    required this.itemHeight,
    required this.origin,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    // Without movement the menu is simply there.
    final allowed = motionAllowed(context);

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: allowed ? calmMotion : Duration.zero,
      curve: softEase,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.scale(
          scale: 0.92 + 0.08 * t,
          alignment: origin,
          child: child,
        ),
      ),
      child: Material(
        elevation: 10,
        color: scheme.surface,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final item in items)
                _OriginMenuEntry(
                  item: item,
                  height: itemHeight,
                  onDismiss: onDismiss,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One entry of the menu.
class _OriginMenuEntry extends StatelessWidget {
  final OriginMenuItem item;
  final double height;
  final VoidCallback onDismiss;

  const _OriginMenuEntry({
    required this.item,
    required this.height,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = item.destructive ? scheme.error : scheme.onSurface;

    return InkWell(
      onTap: item.onTap == null
          ? null
          : () {
              onDismiss();
              item.onTap!();
            },
      splashColor: scheme.primary.withValues(alpha: 0.08),
      child: SizedBox(
        height: height,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              if (item.icon != null) ...[
                Icon(item.icon, size: 18, color: color),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(color: color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
