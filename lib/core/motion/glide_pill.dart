import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// One entry of a [GlidePill].
class GlidePillItem<T> {
  /// The value the entry stands for.
  final T value;

  /// The text of the entry.
  final String label;

  /// The icon in front of the text.
  final IconData? icon;

  const GlidePillItem({required this.value, required this.label, this.icon});
}

/// A row of buttons with a pill which **glides** to the selected one.
///
/// The segmented control of iOS does not redraw a border around the selected
/// entry — the background itself slides from one entry to the next. This
/// widget does the same: the pill moves under the finger and settles there.
///
/// Every entry is as wide as its own word (plus a little air around it), so
/// the labels never touch each other and none of them is cut off. When the
/// entries do not fit into the width of the screen the whole strip slides
/// sideways instead of squeezing the words together.
class GlidePill<T> extends StatelessWidget {
  /// The entries of the control.
  final List<GlidePillItem<T>> items;

  /// The value which is selected.
  final T selected;

  /// Called with the value of the entry the user tapped.
  final ValueChanged<T>? onSelected;

  /// The height of the control.
  final double height;

  /// The air around the label of an entry.
  final double horizontalPadding;

  /// The narrowest an entry may be — a finger needs a target.
  static const double minimumEntryWidth = 44;

  /// The size of the icon in front of a label.
  static const double _iconSize = 16;

  /// The gap between the icon and the label.
  static const double _iconGap = 6;

  const GlidePill({
    required this.items,
    required this.selected,
    this.onSelected,
    this.height = 40,
    this.horizontalPadding = 6,
    super.key,
  });

  /// The width which the label of the entry needs.
  ///
  /// The text is measured with the **bold** style, because that is the
  /// style of the selected entry — the bold word is the wider one, so
  /// every entry has enough room for its own label in both styles.
  double _entryWidth(
    GlidePillItem<T> item,
    TextStyle style,
    TextDirection direction,
    TextScaler scaler,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: item.label, style: style),
      textDirection: direction,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final textWidth = painter.width;
    painter.dispose();

    final iconWidth = item.icon == null ? 0.0 : _iconSize + _iconGap;

    return (textWidth + iconWidth + 2 * horizontalPadding).clamp(
      minimumEntryWidth,
      double.infinity,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);

    final index = items.indexWhere((item) => item.value == selected);
    final activeIndex = index < 0 ? 0 : index;

    // Without movement the pill is already under the selected entry.
    final allowed = motionAllowed(context);

    final labelStyle =
        theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600) ??
        const TextStyle(fontSize: 12, fontWeight: FontWeight.w600);

    // The width of every entry is measured from its own label.
    final widths = <double>[
      for (final item in items)
        _entryWidth(item, labelStyle, direction, scaler),
    ];

    // Where the gliding pill has to sit: the sum of the entries in front
    // of the selected one.
    var pillLeft = 0.0;
    for (var i = 0; i < activeIndex; i++) {
      pillLeft += widths[i];
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth = widths.fold<double>(0, (sum, width) => sum + width);

        final strip = Container(
          height: height,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.7),
            borderRadius: BorderRadius.circular(height / 2),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              // The pill which glides to the selected entry.
              AnimatedPositioned(
                duration: allowed ? calmMotion : Duration.zero,
                curve: softEase,
                left: pillLeft,
                top: 0,
                bottom: 0,
                width: widths[activeIndex],
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    borderRadius: BorderRadius.circular(height / 2),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.10),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
              // The entries themselves — each one in its own column, so the
              // words stand in the middle of the strip and never touch.
              SizedBox(
                width: totalWidth,
                height: height,
                child: Row(
                  children: [
                    for (var i = 0; i < items.length; i++)
                      SizedBox(
                        width: widths[i],
                        height: height,
                        child: _GlidePillEntry(
                          label: items[i].label,
                          icon: items[i].icon,
                          selected: items[i].value == selected,
                          onTap: onSelected == null
                              ? null
                              : () => onSelected!(items[i].value),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );

        // The strip is wider than the room it has: it slides sideways
        // instead of squeezing the words together.
        if (totalWidth <= constraints.maxWidth) return strip;

        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: strip,
        );
      },
    );
  }
}

class _GlidePillEntry extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool selected;
  final VoidCallback? onTap;

  const _GlidePillEntry({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = selected ? scheme.primary : scheme.onSurfaceVariant;

    return Semantics(
      button: true,
      selected: selected,
      child: ExcludeSemantics(
        child: InkWell(
          onTap: onTap,
          splashColor: scheme.primary.withValues(alpha: 0.08),
          highlightColor: Colors.transparent,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: GlidePill._iconSize, color: color),
                const SizedBox(width: GlidePill._iconGap),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: color,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
