// Box layout for Prism's sliver-only collapsible groups.
// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

class CollapsibleSection extends StatefulWidget {
  const CollapsibleSection({
    super.key,
    required this.label,
    required this.itemCount,
    required this.itemBuilder,
    this.initiallyExpanded = true,
    this.collapsible = true,
    this.showCount = true,
    this.headerStyle,
    this.loading = false,
    this.onExpandedChanged,
  });
  final String label;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final bool initiallyExpanded;
  final bool collapsible;
  final bool showCount;
  final TextStyle? headerStyle;
  final bool loading;
  final ValueChanged<bool>? onExpandedChanged;
  @override
  State<CollapsibleSection> createState() => _CollapsibleSectionState();
}

class _CollapsibleSectionState extends State<CollapsibleSection>
    with SingleTickerProviderStateMixin {
  late bool _expanded = widget.initiallyExpanded;
  late final _controller = AnimationController(
    vsync: this,
    value: _expanded || !widget.collapsible ? 1 : 0,
  );
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _toggle() {
    final expanded = !_expanded;
    setState(() => _expanded = expanded);
    widget.onExpandedChanged?.call(expanded);
    UnfoldMotion.run(
      _controller,
      open: _expanded,
      animate: !MediaQuery.disableAnimationsOf(context),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      CollapsibleHeader(
        label: widget.label,
        count: widget.itemCount,
        showCount: widget.showCount,
        labelStyle: widget.headerStyle,
        trailing: widget.loading ? const ActivityIndicator(size: 16) : null,
        unfold: _controller,
        onToggle: widget.collapsible ? _toggle : null,
      ),
      AnimatedSize(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : midDuration,
        alignment: Alignment.topCenter,
        child: SizeTransition(
          sizeFactor: _controller,
          alignment: Alignment.topCenter,
          child: generateGroup([
            for (var i = 0; i < widget.itemCount; i++)
              widget.itemBuilder(context, i),
          ]),
        ),
      ),
    ],
  );
}
