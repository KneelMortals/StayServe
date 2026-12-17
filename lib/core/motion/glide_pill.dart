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

  const GlidePillItem({
    required this.value,
    required this.label,
    this.icon,
  });
}

/// A row of buttons with a pill which **glides** to the selected one.
///
/// The segmented control of iOS does not redraw a border around the selected
/// entry — the background itself slides from one entry to the next. This
/// widget does the same: the pill moves under the finger and settles there.
///
/// Every entry has the same width, so the pill always fits exactly over the
/// selected entry.
class GlidePill<T> extends StatelessWidget {
  /// The entries of the control.
  final List<GlidePillItem<T>> items;

  /// The value which is selected.
  final T selected;

  /// Called with the value of the entry the user tapped.
  final ValueChanged<T>? onSelected;

  /// The height of the control.
  final double height;

  const GlidePill({
    required this.items,
    required this.selected,
    this.onSelected,
    this.height = 40,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final index = items.indexWhere((item) => item.value == selected);
    final activeIndex = index < 0 ? 0 : index;

    // Without movement the pill is already under the selected entry.
    final allowed = motionAllowed(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final itemWidth = constraints.maxWidth / items.length;

        return Container(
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
                left: activeIndex * itemWidth,
                top: 0,
                bottom: 0,
                width: itemWidth,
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
              Row(
                children: [
                  for (final item in items)
                    SizedBox(
                      width: itemWidth,
                      child: _GlidePillEntry(
                        label: item.label,
                        icon: item.icon,
                        selected: item.value == selected,
                        onTap: onSelected == null
                            ? null
                            : () => onSelected!(item.value),
                      ),
                    ),
                ],
              ),
            ],
          ),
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
                Icon(icon, size: 16, color: color),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  label,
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
