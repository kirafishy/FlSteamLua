import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/feedback.dart' as appui;

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/settings_store.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import 'log_entry.dart';
import 'log_service.dart';

class LogsPage extends StatefulWidget {
  const LogsPage({super.key, required this.service, this.settings});
  final LogService service;
  final SettingsStore? settings;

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
  int _filterRevision = 0;
  List<LogEntry>? _visibleCache;
  List<LogEntry>? _visibleCacheSnapshot;
  int _visibleCacheFilterRevision = -1;
  String _visibleCacheLocale = '';
  String _lastIssue = '';

  @override
  void initState() {
    super.initState();
    _snapshot = widget.service.entries;
    widget.service.addListener(_changed);
    widget.settings?.addListener(_settingsChanged);
    widget.service.start();
  }

  @override
  void dispose() {
    widget.service.removeListener(_changed);
    widget.settings?.removeListener(_settingsChanged);
    widget.service.stop();
    _scroll.dispose();
    super.dispose();
  }

  void _settingsChanged() {
    if (mounted) setState(() {});
  }

  void _changed() {
    if (!mounted) return;
    final issues = widget.service.issues;
    final fingerprint = issues
        .map((issue) => '${issue.path}: ${issue.error}')
        .join('\n');
    final issueChanged = fingerprint != _lastIssue;
    final snapshot = _following ? widget.service.entries : null;
    final entriesChanged = snapshot != null && !identical(snapshot, _snapshot);
    if (entriesChanged || issueChanged) {
      setState(() {
        if (entriesChanged) _snapshot = snapshot;
      });
    }
    if (fingerprint.isNotEmpty && fingerprint != _lastIssue) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) appui.showAppError(context, StateError(fingerprint));
      });
    }
    _lastIssue = fingerprint;
    if (entriesChanged) _jumpToEnd();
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

  flapp.RecordTone _tone(LogLevel level) => switch (level) {
    LogLevel.error => flapp.RecordTone.error,
    LogLevel.warning => flapp.RecordTone.warning,
    _ => flapp.RecordTone.neutral,
  };

  void _toggle<T>(Set<T> values, T value) => setState(() {
    if (!values.add(value)) values.remove(value);
    _filterRevision++;
  });

  void _search(String query) {
    if (_query == query) return;
    setState(() {
      _query = query;
      _filterRevision++;
    });
  }

  List<LogEntry> get _visible {
    final locale = Localizations.localeOf(context).toLanguageTag();
    final cached = _visibleCache;
    if (cached != null &&
        identical(_visibleCacheSnapshot, _snapshot) &&
        _visibleCacheFilterRevision == _filterRevision &&
        _visibleCacheLocale == locale) {
      return cached;
    }

    final terms = _query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList(growable: false);
    final List<LogEntry> visible;
    if (terms.isEmpty && _sources.isEmpty && _levels.isEmpty) {
      visible = _snapshot;
    } else {
      final sourceNames = terms.isEmpty
          ? const <LogSource, String>{}
          : {
              for (final source in LogSource.values)
                source: _sourceName(source).toLowerCase(),
            };
      final levelNames = terms.isEmpty
          ? const <LogLevel, String>{}
          : {
              for (final level in LogLevel.values)
                level: _levelName(level).toLowerCase(),
            };
      visible = _snapshot
          .where((entry) {
            if (_sources.isNotEmpty && !_sources.contains(entry.source)) {
              return false;
            }
            if (_levels.isNotEmpty && !_levels.contains(entry.level)) {
              return false;
            }
            if (terms.isEmpty) return true;
            final text =
                '${entry.text} ${sourceNames[entry.source]} '
                        '${levelNames[entry.level]}'
                    .toLowerCase();
            return terms.every(text.contains);
          })
          .toList(growable: false);
    }
    _visibleCache = visible;
    _visibleCacheSnapshot = _snapshot;
    _visibleCacheFilterRevision = _filterRevision;
    _visibleCacheLocale = locale;
    return visible;
  }

  Future<void> _copy(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) appui.showAppSuccess(context, context.l10n.logsCopied);
    } catch (error) {
      if (mounted) appui.showAppError(context, error);
    }
  }

  String _logText(Iterable<LogEntry> entries) =>
      entries.map((entry) => entry.text).join('\n');

  Future<String> _writeTemporaryLog(List<LogEntry> entries) async {
    final file = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}'
      'fl_steam_lua_logs_${DateTime.now().microsecondsSinceEpoch}.log',
    );
    await file.writeAsString(_logText(entries), flush: true);
    return file.path;
  }

  Future<void> _export(List<LogEntry> entries) async {
    final texts = context.l10n;
    final path = await FilePicker.platform.saveFile(
      dialogTitle: texts.logsExport,
      fileName: 'fl_steam_lua_logs.log',
      type: FileType.custom,
      allowedExtensions: ['log', 'txt'],
    );
    if (path == null) return;
    try {
      await File(path).writeAsString(_logText(entries), flush: true);
      if (mounted) appui.showAppSuccess(context, texts.logsExported);
    } catch (error) {
      if (mounted) appui.showAppError(context, error);
    }
  }

  Future<void> _share(List<LogEntry> entries) async {
    final texts = context.l10n;
    try {
      final path = await _writeTemporaryLog(entries);
      final result = await SharePlus.instance.share(
        ShareParams(
          title: texts.logsTitle,
          text: texts.logsShareText,
          files: [XFile(path)],
        ),
      );
      if (!mounted) return;
      if (result.status == ShareResultStatus.success) {
        appui.showAppSuccess(context, texts.logsShared);
      }
    } catch (error) {
      if (mounted) appui.showAppError(context, error);
    }
  }

  Widget _exportMenu(List<LogEntry> entries) => ui.PopupAnchor(
    targetBuilder: (open) => flapp.DashboardIconButton(
      key: const ValueKey('logs-export-share'),
      glyph: flapp.AppGlyphs.export,
      tooltip: context.l10n.logsExportShare,
      onPressed: entries.isEmpty ? null : open,
    ),
    popupBuilder: (_) => ui.PopupMenu(
      items: [
        ui.PopupMenuItem(
          label: context.l10n.logsExport,
          onPressed: () => _export(entries),
        ),
        ui.PopupMenuItem(
          label: context.l10n.logsShare,
          onPressed: () => _share(entries),
        ),
      ],
    ),
  );

  void _detail(LogEntry entry) => ui.showModalSideSheet<void>(
    context: context,
    builder: (context) => flapp.SideSheetScaffold(
      title: context.l10n.logsDetail,
      actions: [
        flapp.SideSheetHeaderButton(
          tooltip: UiLocalizations.of(context).copy,
          icon: const ui.GlyphIcon(flapp.AppGlyphs.copy),
          onPressed: () => _copy(entry.text),
        ),
      ],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          16,
          flapp.SideSheetScaffold.headerHeight + 16,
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

  List<flapp.RecordColumn<LogEntry>> _columns(double width) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return [
      flapp.RecordColumn(
        ui.TableColumn('time', context.l10n.logsTime, width: 112 * scale),
        cell: (_, entry) =>
            flapp.RecordCellText(_clock(entry.time), muted: true),
        sortKey: (entry) => entry.time,
      ),
      flapp.RecordColumn(
        ui.TableColumn('source', context.l10n.logsSource, width: 116 * scale),
        cell: (_, entry) => flapp.RecordCellText(_sourceName(entry.source)),
        sortKey: (entry) => entry.source.index,
      ),
      flapp.RecordColumn(
        ui.TableColumn('level', context.l10n.logsLevel, width: 86 * scale),
        cell: (_, entry) => Align(
          alignment: Alignment.centerLeft,
          child: flapp.RecordLabel(
            label: _levelName(entry.level),
            tone: _tone(entry.level),
            onPressed: () => _toggle(_levels, entry.level),
          ),
        ),
        sortKey: (entry) => entry.level.index,
      ),
      if (width >= 1000 * scale)
        flapp.RecordColumn(
          ui.TableColumn('module', context.l10n.logsModule, width: 142 * scale),
          cell: (_, entry) => flapp.RecordCellText(entry.module, muted: true),
          sortKey: (entry) => entry.module,
        ),
      flapp.RecordColumn(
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
      ? DateTime.tryParse(time)
                ?.toLocal()
                .toString()
                .split(' ')
                .last
                .split('.')
                .first ??
            time
      : time.contains(' ')
      ? time.split(' ').last
      : time.isEmpty
      ? '—'
      : time;

  ({int sources, int levels}) _filterCounts(double width) {
    final style =
        ButtonTheme.of(context).filled?.textStyle ??
        AppTextStyle.subheadline.of(context);
    double buttonWidth(String label) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final width = painter.width.ceilToDouble() + 28;
      painter.dispose();
      return width;
    }

    var used = 0.0;
    var sources = 0;
    var levels = 0;
    for (final source in LogSource.values) {
      final next =
          used + (sources == 0 ? 0 : 8) + buttonWidth(_sourceName(source));
      if (next > width) break;
      used = next;
      sources++;
    }
    if (sources == LogSource.values.length) {
      for (final level in LogLevel.values) {
        final next =
            used + (levels == 0 ? 17 : 8) + buttonWidth(_levelName(level));
        if (next > width) break;
        used = next;
        levels++;
      }
    }
    return (sources: sources, levels: levels);
  }

  Widget _filterButton({
    required String id,
    required String label,
    required bool selected,
    required VoidCallback onPressed,
  }) => SizedBox(
    height: ui.TonalButtonSize.section.button,
    child: ui.Card(
      key: ValueKey(id),
      isSelected: selected,
      fillsSelection: true,
      shape: ui.AppShape.full,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      onPressed: onPressed,
      child: Text(label),
    ),
  );

  Widget _filterOverflow({required int sources, required int levels}) =>
      ui.PopupAnchor(
        targetBuilder: (open) => flapp.DashboardIconButton(
          key: const ValueKey('log-filter-overflow'),
          glyph: flapp.AppGlyphs.more,
          tooltip: context.l10n.logsFilter,
          selected:
              LogSource.values.skip(sources).any(_sources.contains) ||
              LogLevel.values.skip(levels).any(_levels.contains),
          onPressed: open,
        ),
        popupBuilder: (_) => ui.PopupMenu(
          items: [
            for (final source in LogSource.values.skip(sources))
              ui.PopupMenuItem(
                label: _sourceName(source),
                checked: _sources.contains(source),
                section: source.index == sources
                    ? ui.PopupMenuSection(title: context.l10n.logsSource)
                    : null,
                onPressed: () => _toggle(_sources, source),
              ),
            for (final level in LogLevel.values.skip(levels))
              ui.PopupMenuItem(
                label: _levelName(level),
                checked: _levels.contains(level),
                section: level.index == levels
                    ? ui.PopupMenuSection(title: context.l10n.logsLevel)
                    : null,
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
    return LayoutBuilder(
      builder: (context, constraints) {
        final counts = _filterCounts(constraints.maxWidth - 32);
        final hasOverflow =
            counts.sources < LogSource.values.length ||
            counts.levels < LogLevel.values.length;
        return flapp.AppScaffold(
          title: context.l10n.logsTitle,
          searchState: flapp.AppBarSearchState(onSearch: _search),
          searchHint: context.l10n.logsSearch,
          actionGroups: [
            [
              flapp.DashboardIconButton(
                glyph: flapp.AppGlyphs.arrowDown,
                tooltip: _following
                    ? context.l10n.logsPause
                    : context.l10n.logsFollow,
                selected: _following,
                onPressed: () => _follow(!_following),
              ),
              if (hasOverflow)
                _filterOverflow(sources: counts.sources, levels: counts.levels),
            ],
            [
              if (widget.settings case final settings?)
                flapp.DashboardIconButton(
                  glyph: settings.appLogCaptureEnabled
                      ? flapp.AppGlyphs.logs
                      : flapp.AppGlyphs.warning,
                  tooltip: context.l10n.logsCapture,
                  selected: settings.appLogCaptureEnabled,
                  onPressed: () async {
                    final enabled = !settings.appLogCaptureEnabled;
                    await settings.set('appLogCaptureEnabled', enabled);
                    widget.service.application.setCaptureEnabled(enabled);
                  },
                ),
              flapp.DashboardIconButton(
                glyph: flapp.AppGlyphs.copy,
                tooltip: context.l10n.logsCopyVisible,
                onPressed: entries.isEmpty
                    ? null
                    : () => _copy(_logText(entries)),
              ),
              _exportMenu(entries),
              flapp.DashboardIconButton(
                glyph: flapp.AppGlyphs.broom,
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
          ],
          body: Padding(
            padding: const EdgeInsets.only(top: flapp.pageContentTopInset),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (counts.sources > 0 || counts.levels > 0)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Row(
                      key: const ValueKey('log-filter-row'),
                      spacing: 8,
                      children: [
                        for (final source in LogSource.values.take(
                          counts.sources,
                        ))
                          _filterButton(
                            id: 'log-source-${source.name}',
                            label: _sourceName(source),
                            selected: _sources.contains(source),
                            onPressed: () => _toggle(_sources, source),
                          ),
                        if (counts.sources > 0 && counts.levels > 0)
                          SizedBox(
                            key: const ValueKey('log-filter-divider'),
                            width: 1,
                            height: 20,
                            child: ColoredBox(
                              color: Theme.of(context)
                                  .colorScheme
                                  .outlineVariant,
                            ),
                          ),
                        for (final level in LogLevel.values.take(counts.levels))
                          _filterButton(
                            id: 'log-level-${level.name}',
                            label: _levelName(level),
                            selected: _levels.contains(level),
                            onPressed: () => _toggle(_levels, level),
                          ),
                      ],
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
                      illustration: flapp.AppIllustration.data,
                    ),
                    searchStatus: ui.NullStatus(
                      label: context.l10n.logsNoMatches,
                      illustration: flapp.AppIllustration.search,
                    ),
                    child: flapp.RecordTableFrame<LogEntry>(
                      key: ValueKey(_tableGeneration),
                      tableId: 'runtime-logs',
                      items: entries,
                      contentEndInset: ui.Scrollbar.gutterOf(context),
                      columnsOf: _columns,
                      onSortChanged: (sort) {
                        _sorted = sort != null;
                        _follow(sort == null);
                      },
                      builder: (context, table, items) => ui.Scrollbar(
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
                                return flapp.RecordTableRow(
                                  key: ValueKey(entry.id),
                                  table: table,
                                  cells: table.cellsOf(context, entry),
                                  striped: index.isEven,
                                  onTap: () => _detail(entry),
                                );
                              }
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: flapp.RecordListItem(
                                  key: ValueKey(entry.id),
                                  onTap: () => _detail(entry),
                                  header: flapp.RecordHeader(
                                    children: [
                                      flapp.RecordTimestamp(_clock(entry.time)),
                                      flapp.RecordLabel(
                                        label: _sourceName(entry.source),
                                      ),
                                      flapp.RecordLabel(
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
      },
    );
  }
}
