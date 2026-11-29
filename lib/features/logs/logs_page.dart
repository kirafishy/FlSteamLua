import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../ui/localization.dart';
import '../../ui/ui.dart' as ui;
import 'log_entry.dart';
import 'log_service.dart';

class LogsPage extends StatefulWidget {
  const LogsPage({super.key, required this.service});
  final LogService service;

  @override
  State<LogsPage> createState() => _LogsPageState();
}

class _LogsPageState extends State<LogsPage> {
  final _scroll = ScrollController();
  final _sources = <LogSource>{};
  final _levels = <LogLevel>{};
  late final _physics = ui.FollowEndScrollPhysics(
    isFollowing: () => _following,
  );
  List<LogEntry> _snapshot = const [];
  String _query = '';
  bool _following = true;
  bool _sorted = false;
  int _tableGeneration = 0;
  String _lastIssue = '';

  @override
  void initState() {
    super.initState();
    _snapshot = widget.service.entries;
    widget.service.addListener(_changed);
    widget.service.start();
  }

  @override
  void dispose() {
    widget.service.removeListener(_changed);
    widget.service.stop();
    _scroll.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {
      if (_following) _snapshot = widget.service.entries;
    });
    final issues = widget.service.issues;
    final fingerprint = issues
        .map((issue) => '${issue.path}: ${issue.error}')
        .join('\n');
    if (fingerprint.isNotEmpty && fingerprint != _lastIssue) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ui.showAppError(context, StateError(fingerprint));
      });
    }
    _lastIssue = fingerprint;
    if (_following) _jumpToEnd();
  }

  void _jumpToEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && _following && _scroll.hasClients) {
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    }
  });

  void _follow(bool value) {
    setState(() {
      if (value && _sorted) {
        _sorted = false;
        _tableGeneration++;
      }
      _following = value;
      if (_following) _snapshot = widget.service.entries;
    });
    if (_following) _jumpToEnd();
  }

  String _sourceName(LogSource source) => switch (source) {
    LogSource.application => context.l10n.logsApplication,
    LogSource.kernel => context.l10n.kernel,
    LogSource.cloud => context.l10n.cloudSaves,
  };

  String _levelName(LogLevel level) => switch (level) {
    LogLevel.trace => context.l10n.logsTrace,
    LogLevel.debug => context.l10n.logsDebug,
    LogLevel.info => context.l10n.logsInfo,
    LogLevel.warning => context.l10n.logsWarning,
    LogLevel.error => context.l10n.logsError,
    LogLevel.unknown => context.l10n.logsUnspecified,
  };

  ui.RecordTone _tone(LogLevel level) => switch (level) {
    LogLevel.error => ui.RecordTone.error,
    LogLevel.warning => ui.RecordTone.warning,
    _ => ui.RecordTone.neutral,
  };

  void _toggle<T>(Set<T> values, T value) => setState(() {
    if (!values.add(value)) values.remove(value);
  });

  List<LogEntry> get _visible {
    final terms = _query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty);
    return _snapshot
        .where((entry) {
          if (_sources.isNotEmpty && !_sources.contains(entry.source)) {
            return false;
          }
          if (_levels.isNotEmpty && !_levels.contains(entry.level)) {
            return false;
          }
          final text =
              '${entry.text} ${_sourceName(entry.source)} ${_levelName(entry.level)}'
                  .toLowerCase();
          return terms.every(text.contains);
        })
        .toList(growable: false);
  }

  Future<void> _copy(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) ui.showAppSuccess(context, context.l10n.logsCopied);
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    }
  }

  void _detail(LogEntry entry) => ui.showModalSideSheet<void>(
    context: context,
    builder: (context) => ui.SideSheetScaffold(
      title: context.l10n.logsDetail,
      actions: [
        ui.SideSheetHeaderButton(
          tooltip: MaterialLocalizations.of(context).copyButtonLabel,
          icon: const ui.GlyphIcon(ui.AppGlyphs.copy),
          onPressed: () => _copy(entry.text),
        ),
      ],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          16,
          ui.SideSheetScaffold.headerHeight + 16,
          16,
          24,
        ),
        children: [
          ui.generateSection(
            items: [
              ui.DecorationListItem(
                title: Text(context.l10n.logsTime),
                subtitle: Text(entry.time.isEmpty ? '—' : entry.time),
              ),
              ui.DecorationListItem(
                title: Text(context.l10n.logsSource),
                subtitle: Text(_sourceName(entry.source)),
              ),
              ui.DecorationListItem(
                title: Text(context.l10n.logsLevel),
                subtitle: Text(_levelName(entry.level)),
              ),
              ui.DecorationListItem(
                title: Text(context.l10n.logsModule),
                subtitle: Text(entry.module),
              ),
              ui.DecorationListItem(
                title: Text(context.l10n.logsFile),
                subtitle: SelectableText(
                  entry.line > 0
                      ? '${entry.filePath}:${entry.line}'
                      : entry.filePath,
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: SelectableText(entry.message),
          ),
        ],
      ),
    ),
  );

  List<ui.RecordColumn<LogEntry>> _columns(double width) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return [
      ui.RecordColumn(
        ui.TableColumn('time', context.l10n.logsTime, width: 112 * scale),
        cell: (_, entry) => ui.RecordCellText(_clock(entry.time), muted: true),
        sortKey: (entry) => entry.time,
      ),
      ui.RecordColumn(
        ui.TableColumn('source', context.l10n.logsSource, width: 116 * scale),
        cell: (_, entry) => ui.RecordCellText(_sourceName(entry.source)),
        sortKey: (entry) => entry.source.index,
      ),
      ui.RecordColumn(
        ui.TableColumn('level', context.l10n.logsLevel, width: 86 * scale),
        cell: (_, entry) => Align(
          alignment: Alignment.centerLeft,
          child: ui.RecordLabel(
            label: _levelName(entry.level),
            tone: _tone(entry.level),
            onPressed: () => _toggle(_levels, entry.level),
          ),
        ),
        sortKey: (entry) => entry.level.index,
      ),
      if (width >= 1000 * scale)
        ui.RecordColumn(
          ui.TableColumn('module', context.l10n.logsModule, width: 142 * scale),
          cell: (_, entry) => ui.RecordCellText(entry.module, muted: true),
          sortKey: (entry) => entry.module,
        ),
      ui.RecordColumn(
        ui.TableColumn('message', context.l10n.logsMessage, flex: 1),
        cell: (_, entry) => Text(
          entry.message.replaceAll('\n', ' '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: entry.level == LogLevel.error
              ? TextStyle(color: Theme.of(context).colorScheme.error)
              : null,
        ),
      ),
    ];
  }

  String _clock(String time) => time.contains('T')
      ? DateTime.tryParse(
              time,
            )?.toLocal().toString().split(' ').last.split('.').first ??
            time
      : time.contains(' ')
      ? time.split(' ').last
      : time.isEmpty
      ? '—'
      : time;

  Widget _filterMenu() => ui.CommonPopupBox(
    targetBuilder: (open) => ui.DashboardIconButton(
      glyph: ui.AppGlyphs.filter,
      tooltip: context.l10n.logsFilter,
      selected: _sources.isNotEmpty || _levels.isNotEmpty,
      onPressed: open,
    ),
    popupBuilder: (_) => ui.CommonPopupMenu(
      items: [
        for (final source in LogSource.values)
          ui.CommonPopupMenuItem(
            label: _sourceName(source),
            checked: _sources.contains(source),
            onPressed: () => _toggle(_sources, source),
          ),
        for (final level in LogLevel.values)
          ui.CommonPopupMenuItem(
            label: _levelName(level),
            checked: _levels.contains(level),
            onPressed: () => _toggle(_levels, level),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final entries = _visible;
    final filtered =
        _sources.isNotEmpty || _levels.isNotEmpty || _query.isNotEmpty;
    return ui.CommonScaffold(
      title: context.l10n.logsTitle,
      searchState: ui.AppBarSearchState(
        onSearch: (query) => setState(() => _query = query),
      ),
      searchHint: context.l10n.logsSearch,
      actions: [
        _filterMenu(),
        ui.DashboardIconButton(
          glyph: ui.AppGlyphs.arrowDown,
          tooltip: _following
              ? context.l10n.logsPause
              : context.l10n.logsFollow,
          selected: _following,
          onPressed: () => _follow(!_following),
        ),
        ui.DashboardIconButton(
          glyph: ui.AppGlyphs.copy,
          tooltip: context.l10n.logsCopyVisible,
          onPressed: entries.isEmpty
              ? null
              : () => _copy(entries.map((entry) => entry.text).join('\n')),
        ),
        ui.DashboardIconButton(
          glyph: ui.AppGlyphs.broom,
          tooltip: context.l10n.logsClearView,
          onPressed: () {
            widget.service.clearView();
            setState(() {
              _snapshot = widget.service.entries;
              _sorted = false;
              _following = true;
              _tableGeneration++;
            });
          },
        ),
      ],
      body: Padding(
        padding: const EdgeInsets.only(top: ui.pageContentTopInset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_sources.isNotEmpty || _levels.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    spacing: 8,
                    children: [
                      for (final source in _sources)
                        ui.CommonChip(
                          label: _sourceName(source),
                          onDeleted: () => _toggle(_sources, source),
                        ),
                      for (final level in _levels)
                        ui.CommonChip(
                          label: _levelName(level),
                          onDeleted: () => _toggle(_levels, level),
                        ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: ui.NullStatusSwitcher(
                isLoading: widget.service.loading && _snapshot.isEmpty,
                isEmpty: entries.isEmpty,
                isSearching: filtered,
                nullStatus: ui.NullStatus(
                  label: context.l10n.logsEmpty,
                  description: context.l10n.logsEmptyDescription,
                ),
                searchStatus: ui.NullStatus(
                  label: context.l10n.logsNoMatches,
                  illustration: ui.NullStatusIllustration.search,
                ),
                child: ui.RecordTableFrame<LogEntry>(
                  key: ValueKey(_tableGeneration),
                  tableId: 'runtime-logs',
                  items: entries,
                  columnsOf: _columns,
                  onSortChanged: (sort) {
                    _sorted = sort != null;
                    _follow(sort == null);
                  },
                  builder: (context, table, items) => ui.CommonScrollBar(
                    controller: _scroll,
                    child: ui.ScrollToEndBox(
                      controller: _scroll,
                      enable: _following,
                      onCancelToEnd: () => _follow(false),
                      onResumeToEnd: () => _follow(true),
                      child: ListView.builder(
                        key: const ValueKey('log-entries'),
                        controller: _scroll,
                        physics: _physics,
                        padding: const EdgeInsets.only(top: 4, bottom: 16),
                        itemCount: items.length,
                        itemExtent: table?.rowHeight,
                        itemBuilder: (context, index) {
                          final entry = items[index];
                          if (table != null) {
                            return ui.RecordTableRow(
                              key: ValueKey(entry.id),
                              table: table,
                              cells: table.cellsOf(context, entry),
                              striped: index.isEven,
                              onTap: () => _detail(entry),
                            );
                          }
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: ui.RecordListItem(
                              key: ValueKey(entry.id),
                              onTap: () => _detail(entry),
                              header: ui.RecordHeader(
                                children: [
                                  ui.RecordTimestamp(_clock(entry.time)),
                                  ui.RecordLabel(
                                    label: _sourceName(entry.source),
                                  ),
                                  ui.RecordLabel(
                                    label: _levelName(entry.level),
                                    tone: _tone(entry.level),
                                  ),
                                ],
                              ),
                              body: Text(
                                entry.message,
                                maxLines: 4,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
