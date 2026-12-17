import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// A search bar which **unfolds into a field**.
///
/// A search field which is always on the screen takes the room of the
/// content and pushes everything else down. This one starts as a quiet bar
/// with the hint in it and unfolds into a real field when it is tapped, so
/// the list keeps its place until the user really wants to search.
class SearchExpand extends StatefulWidget {
  /// The controller of the field.
  final TextEditingController controller;

  /// The grey text inside the field.
  final String hintText;

  /// Called whenever the text of the field changes.
  final ValueChanged<String>? onChanged;

  /// Called with the text when the user presses the search key of the
  /// keyboard.
  final ValueChanged<String>? onSubmitted;

  /// Called when the search is closed.
  final VoidCallback? onClosed;

  /// The name of the field for the screen reader.
  final String? semanticLabel;

  const SearchExpand({
    required this.controller,
    this.hintText = 'Search',
    this.onChanged,
    this.onSubmitted,
    this.onClosed,
    this.semanticLabel,
    super.key,
  });

  @override
  State<SearchExpand> createState() => _SearchExpandState();
}

class _SearchExpandState extends State<SearchExpand>
    with SingleTickerProviderStateMixin {
  late final AnimationController _expand;
  final FocusNode _focus = FocusNode();

  bool get _isOpen => _expand.value > 0.5;

  @override
  void initState() {
    super.initState();
    _expand = AnimationController(
      vsync: this,
      duration: calmMotion,
      reverseDuration: quickMotion,
    );
  }

  @override
  void dispose() {
    _focus.dispose();
    _expand.stop();
    _expand.dispose();
    super.dispose();
  }

  void _open() {
    if (_isOpen) return;
    if (motionAllowed(context)) {
      _expand.forward();
    } else {
      // Without movement the field is simply there.
      _expand.value = 1;
    }
    _focus.requestFocus();
  }

  void _close() {
    if (!_isOpen) return;
    if (motionAllowed(context)) {
      _expand.reverse();
    } else {
      _expand.value = 0;
    }
    _focus.unfocus();
    widget.controller.clear();
    widget.onChanged?.call('');
    widget.onClosed?.call();
  }

  void _clear() {
    widget.controller.clear();
    widget.onChanged?.call('');
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final hintStyle = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );

    return Semantics(
      textField: true,
      label: widget.semanticLabel ?? widget.hintText,
      child: Container(
        height: 48,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(12),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            const SizedBox(width: 12),
            const Icon(Icons.search, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _open,
                child: AnimatedBuilder(
                  animation: Listenable.merge([_expand, widget.controller]),
                  builder: (context, _) {
                    final t = softEase.transform(_expand.value);

                    if (t <= 0.001) {
                      // The bar is quiet until it is asked to search.
                      return Text(
                        widget.hintText,
                        style: hintStyle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      );
                    }

                    return Opacity(
                      opacity: t,
                      child: TextField(
                        controller: widget.controller,
                        focusNode: _focus,
                        onChanged: widget.onChanged,
                        onSubmitted: (value) =>
                            widget.onSubmitted?.call(value),
                        textInputAction: TextInputAction.search,
                        style: theme.textTheme.bodyMedium,
                        decoration: InputDecoration(
                          isDense: true,
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.zero,
                          hintText: widget.hintText,
                          hintStyle: hintStyle,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            AnimatedBuilder(
              animation: Listenable.merge([_expand, widget.controller]),
              builder: (context, _) {
                final t = softEase.transform(_expand.value);
                if (t <= 0.001) return const SizedBox.shrink();

                return Opacity(
                  opacity: t,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.controller.text.isNotEmpty)
                        IconButton(
                          tooltip: 'Clear the search',
                          iconSize: 18,
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.close),
                          onPressed: _clear,
                        ),
                      IconButton(
                        tooltip: 'Close the search',
                        iconSize: 18,
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.keyboard_arrow_down),
                        onPressed: _close,
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
