// Adapted from FlClash lib/widgets/record_table.dart.
// Source: 7fd417fb9a9a277c6a9339a8ac87f907df7c25f7.
// SPDX-License-Identifier: GPL-3.0-only
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'context.dart';
import 'icons/icons.dart';
import 'shape.dart';
import 'surface.dart';
import 'table_layout.dart';
import 'typography.dart';

export 'record.dart' show RecordLabel, RecordTone;

const _recordTableMinWidth = 720.0;
const recordWideTableWidth = 1000.0;
const _recordTableMargin = 8.0;
const _recordCellInset = 8.0;
const _recordCellLineHeight = 20.0;
const _recordHeaderLineHeight = 16.0;
const _recordRowPadding = 8.0;

class RecordColumn<T> {
  const RecordColumn(
    this.layout, {
    required this.cell,
    this.sortKey,
    this.descendingFirst = false,
  });

  final TableColumn layout;
  final Widget Function(BuildContext context, T item) cell;
  final Comparable<Object> Function(T item)? sortKey;
  final bool descendingFirst;

  String get id => layout.id;
}

typedef RecordSort = ({String columnId, bool descending});

/// Three taps select the initial direction, reverse it, then restore list order.
RecordSort? nextRecordSort<T>(RecordSort? sort, RecordColumn<T> column) {
  final first = column.descendingFirst;
  if (sort == null || sort.columnId != column.id) {
    return (columnId: column.id, descending: first);
  }
  if (sort.descending == first) {
    return (columnId: column.id, descending: !first);
  }
  return null;
}

class RecordSorter<T> {
  List<T>? _source;
  RecordSort? _sortedBy;
  bool _reverse = false;
  List<T> _sorted = const [];

  /// [reverse] marks a list shown bottom up, its last item on top.
  List<T> sort(
    List<T> items,
    List<RecordColumn<T>> columns,
    RecordSort? sort, {
    bool reverse = false,
  }) {
    final sortKey = sort == null
        ? null
        : columns
              .where((column) => column.id == sort.columnId)
              .firstOrNull
              ?.sortKey;
    if (sort == null || sortKey == null) return items;
    if (identical(_source, items) && _sortedBy == sort && _reverse == reverse) {
      return _sorted;
    }
    final shown = reverse ? items.reversed.toList() : items;
    final keys = [for (final item in shown) sortKey(item)];
    final direction = sort.descending ? -1 : 1;
    // Indexes preserve the displayed order of entries with equal sort keys.
    final order = List.generate(shown.length, (index) => index)
      ..sort((a, b) {
        final compared = keys[a].compareTo(keys[b]);
        return compared != 0 ? direction * compared : a - b;
      });
    final sorted = [for (final index in order) shown[index]];
    _source = items;
    _sortedBy = sort;
    _reverse = reverse;
    return _sorted = reverse ? sorted.reversed.toList() : sorted;
  }
}

class RecordTable<T> {
  const RecordTable._({
    required this.columns,
    required this.layouts,
    required this.widths,
    required this.rowHeight,
  });

  final List<RecordColumn<T>> columns;
  final List<TableColumn> layouts;
  final List<double> widths;
  final double rowHeight;

  List<Widget> cellsOf(BuildContext context, T item) => [
    for (final column in columns) column.cell(context, item),
  ];
}

/// Holds the header above the scrolling rows. The caller owns page insets.
/// Below 720 logical pixels, [builder] receives a null table for its list view.
class RecordTableFrame<T> extends StatefulWidget {
  const RecordTableFrame({
    super.key,
    required this.tableId,
    required this.items,
    this.reverse = false,
    this.contentEndInset = 0,
    required this.columnsOf,
    required this.builder,
    this.onSortChanged,
  });

  final String tableId;

  /// Supply a new list when records change, so sorted results can be reused.
  final List<T> items;

  /// Whether the list shows [items] bottom up, its last item on top.
  final bool reverse;

  /// Space reserved beside the scrolling rows, also excluded from the header.
  final double contentEndInset;
  final List<RecordColumn<T>> Function(double width) columnsOf;
  final Widget Function(
    BuildContext context,
    RecordTable<T>? table,
    List<T> items,
  )
  builder;
  final ValueChanged<RecordSort?>? onSortChanged;

  @override
  State<RecordTableFrame<T>> createState() => _RecordTableFrameState<T>();
}

class _RecordTableFrameState<T> extends State<RecordTableFrame<T>> {
  final _sorter = RecordSorter<T>();
  RecordSort? _sort;
  Map<String, double> _columnWidths = const {};

  @override
  void didUpdateWidget(RecordTableFrame<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tableId != widget.tableId) {
      _sort = null;
      _columnWidths = const {};
    }
  }

  RecordTable<T>? _tableOf(BuildContext context, double width) {
    if (width < _recordTableMinWidth) return null;
    final columns = widget.columnsOf(width);
    final layouts = [for (final column in columns) column.layout];
    return RecordTable._(
      columns: columns,
      layouts: layouts,
      widths: tableColumnWidths(
        layouts,
        width - _recordTableMargin * 2,
        _columnWidths,
      ),
      rowHeight:
          MediaQuery.textScalerOf(context).scale(_recordCellLineHeight) +
          _recordRowPadding * 2,
    );
  }

  void _sortBy(RecordColumn<T> column) {
    setState(() => _sort = nextRecordSort(_sort, column));
    widget.onSortChanged?.call(_sort);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final table = _tableOf(
        context,
        constraints.maxWidth - widget.contentEndInset,
      );
      if (table == null) return widget.builder(context, null, widget.items);
      final items = _sorter.sort(
        widget.items,
        table.columns,
        _sort,
        reverse: widget.reverse,
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsetsDirectional.only(end: widget.contentEndInset),
            child: _RecordTableHeader(
              table: table,
              sort: _sort,
              onSort: _sortBy,
              onResize: (boundary, delta) => setState(() {
                _columnWidths = resizedTableColumns(
                  table.layouts,
                  table.widths,
                  _columnWidths,
                  boundary,
                  delta,
                );
              }),
              onReset: () => setState(() => _columnWidths = const {}),
            ),
          ),
          Expanded(child: widget.builder(context, table, items)),
        ],
      );
    },
  );
}

class _RecordTableHeader<T> extends StatelessWidget {
  const _RecordTableHeader({
    required this.table,
    required this.sort,
    required this.onSort,
    required this.onResize,
    required this.onReset,
  });

  final RecordTable<T> table;
  final RecordSort? sort;
  final ValueChanged<RecordColumn<T>> onSort;
  final void Function(int boundary, double delta) onResize;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final height =
        MediaQuery.textScalerOf(context).scale(_recordHeaderLineHeight) +
        _recordRowPadding * 2;
    final labelStyle = AppTextStyle.caption1.of(context, emphasized: true);
    final style = labelStyle.copyWith(
      color: colorScheme.onSurfaceVariant,
      height: _recordHeaderLineHeight / labelStyle.fontSize!,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: _recordTableMargin),
      child: Material(
        color: context.raisedSurfaceLevel.colorOf(colorScheme),
        shape: AppShape.all(AppCorner.fit(height)),
        clipBehavior: Clip.antiAlias,
        child: TableColumnResizer(
          columns: table.layouts,
          widths: table.widths,
          onResize: onResize,
          onResizeEnd: () {},
          onReset: onReset,
          child: TableCells(
            columns: table.layouts,
            widths: table.widths,
            height: height,
            inset: 0,
            cells: [
              for (final column in table.columns)
                RecordHeaderCell(
                  label: column.layout.label,
                  end: column.layout.end,
                  style: style,
                  inset: _recordCellInset,
                  descending: sort?.columnId == column.id
                      ? sort?.descending
                      : null,
                  onTap: column.sortKey == null ? null : () => onSort(column),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class RecordHeaderCell extends StatelessWidget {
  const RecordHeaderCell({
    super.key,
    required this.label,
    required this.end,
    required this.style,
    required this.inset,
    required this.descending,
    required this.onTap,
  });

  final String label;
  final bool end;
  final TextStyle style;
  final double inset;

  /// Null unless the rows are sorted by this column.
  final bool? descending;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final descending = this.descending;
    final color = descending == null
        ? style.color
        : context.colorScheme.onSurface;
    final content = Padding(
      padding: EdgeInsets.symmetric(horizontal: inset),
      child: Row(
        mainAxisAlignment: end
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        spacing: 2,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style.copyWith(color: color),
            ),
          ),
          if (descending != null)
            GlyphIcon(
              descending ? AppGlyphs.arrowDown : AppGlyphs.arrowUp,
              size: 12,
              color: color,
            ),
        ],
      ),
    );
    if (onTap == null) return content;
    return InkWell(
      onTap: onTap,
      child: SizedBox.expand(child: content),
    );
  }
}

class RecordTableRow extends StatelessWidget {
  const RecordTableRow({
    super.key,
    required this.table,
    required this.cells,
    required this.striped,
    this.onTap,
  });

  final RecordTable<Object?> table;
  final List<Widget> cells;
  final bool striped;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final style = AppTextStyle.subheadline.of(context);
    final shape = AppShape.all(AppCorner.fit(table.rowHeight));
    final level = striped ? context.raisedSurfaceLevel : context.surfaceLevel;
    final fill = striped ? level.colorOf(colorScheme) : null;
    Widget row = Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        customBorder: shape,
        child: DefaultTextStyle(
          style: style.copyWith(
            color: colorScheme.onSurface,
            height: _recordCellLineHeight / style.fontSize!,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          child: TableCells(
            columns: table.layouts,
            widths: table.widths,
            height: table.rowHeight,
            inset: _recordCellInset,
            cells: cells,
          ),
        ),
      ),
    );
    if (fill != null) {
      row = DecoratedBox(
        decoration: ShapeDecoration(color: fill, shape: shape),
        child: row,
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: _recordTableMargin),
      child: SurfaceScope(level: level, child: row),
    );
  }
}

class RecordCellText extends StatelessWidget {
  const RecordCellText(this.text, {super.key, this.muted = false});

  final String text;
  final bool muted;

  @override
  Widget build(BuildContext context) => Text(
    text.isEmpty ? '—' : text,
    style: muted
        ? TextStyle(color: context.colorScheme.onSurfaceVariant)
        : null,
  );
}
