import 'package:file_picker/file_picker.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../core/task_center.dart';
import '../../ui/localization.dart';
import '../../ui/ui.dart' as ui;
import 'shortcut_icon_service.dart';

class ShortcutIconPage extends StatefulWidget {
  const ShortcutIconPage({
    super.key,
    required this.service,
    required this.tasks,
  });
  final ShortcutIconService service;
  final TaskCenter tasks;

  @override
  State<ShortcutIconPage> createState() => _ShortcutIconPageState();
}

class _ShortcutIconPageState extends State<ShortcutIconPage> {
  ShortcutIconScan? _scan;
  final Set<String> _selected = {};
  final Set<String> _repaired = {};
  final Map<String, String> _failures = {};
  String? _directory;
  bool _busy = false;
  String? _taskId;
  String _query = '';
  late final _search = ui.AppBarSearchState(
    onSearch: (query) => setState(() => _query = query.toLowerCase().trim()),
  );

  Future<void> _pickDirectory() async {
    final path = await FilePicker.platform.getDirectoryPath(
      dialogTitle: context.l10n.shortcutIconChooseFolder,
      initialDirectory: _directory,
    );
    if (path == null || !mounted) return;
    _directory = path;
    await _scanDirectory();
  }

  Future<void> _run(
    String title,
    Future<void> Function(TaskContext) action,
  ) async {
    setState(() => _busy = true);
    try {
      await widget.tasks.run(title, (task) async {
        _taskId = task.task.id;
        await action(task);
      });
    } on TaskCancelled {
      // The task panel already records cancellation.
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    } finally {
      _taskId = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _scanDirectory() =>
      _run(context.l10n.shortcutIconScan, (task) async {
        final scan = await widget.service.scan(
          directory: _directory,
          context: task,
        );
        if (!mounted) return;
        setState(() {
          _scan = scan;
          _directory = scan.directory;
          _selected
            ..clear()
            ..addAll(scan.items.map((item) => item.path));
          _repaired.clear();
          _failures.clear();
        });
      });

  Future<void> _repair() => _run(context.l10n.shortcutIconRepair, (task) async {
    final result = await widget.service.repair(
      _scan!.items.where((item) => _selected.contains(item.path)).toList(),
      context: task,
    );
    if (!mounted) return;
    setState(() {
      _repaired.addAll(result.repaired);
      _selected.removeAll(result.repaired);
      for (final path in result.repaired) {
        _failures.remove(path);
      }
      _failures.addAll(result.failed);
    });
    ui.showAppFeedback(
      context,
      context.l10n.shortcutIconComplete(
        '${result.repaired.length}',
        '${result.failed.length}',
      ),
      level: result.failed.isEmpty
          ? ui.MessageLevel.success
          : ui.MessageLevel.warning,
    );
    if (result.refreshError case final error?) {
      final navigator = Navigator.of(context, rootNavigator: true);
      final texts = context.l10n;
      ui.showAppFeedback(
        context,
        texts.shortcutIconRefreshFailed,
        level: ui.MessageLevel.warning,
        actionState: ui.MessageActionState(
          actionText: texts.details,
          action: () => ui.AppDialogs.alert(
            navigator.context,
            title: texts.shortcutIconTitle,
            message: '$error',
          ),
        ),
      );
    }
  });

  Future<void> _refreshCache() =>
      _run(context.l10n.shortcutIconRefreshCache, (_) async {
        await widget.service.refreshIcons();
        if (mounted) {
          ui.showAppSuccess(context, context.l10n.shortcutIconCacheRefreshed);
        }
      });

  @override
  Widget build(BuildContext context) {
    final texts = context.l10n;
    final scan = _scan;
    final items =
        scan?.items
            .where(
              (item) => '${item.name} ${item.appId} ${item.path}'
                  .toLowerCase()
                  .contains(_query),
            )
            .toList() ??
        const <ShortcutIconCandidate>[];
    final available =
        scan?.items.where((item) => !_repaired.contains(item.path)).toList() ??
        const <ShortcutIconCandidate>[];
    return ui.CommonScaffold(
      title: texts.shortcutIconTitle,
      isLoading: _busy,
      searchState: _search,
      searchHint: texts.searchGamesOrAppid,
      actions: [
        ui.DashboardIconButton(
          key: const ValueKey('shortcut-icon-refresh-cache'),
          glyph: ui.AppGlyphs.sync,
          tooltip: texts.shortcutIconRefreshCache,
          onPressed: _busy ? null : _refreshCache,
        ),
        ui.DashboardIconButton(
          key: const ValueKey('shortcut-icon-folder'),
          glyph: ui.AppGlyphs.resources,
          tooltip: texts.shortcutIconChooseFolder,
          onPressed: _busy ? null : _pickDirectory,
        ),
        ui.DashboardIconButton(
          key: const ValueKey('shortcut-icon-scan'),
          glyph: ui.AppGlyphs.refresh,
          tooltip: texts.shortcutIconScan,
          onPressed: _busy ? null : _scanDirectory,
        ),
        if (available.isNotEmpty)
          ui.DashboardIconButton(
            key: const ValueKey('shortcut-icon-select-all'),
            glyph: ui.AppGlyphs.checkDouble,
            tooltip: _selected.length == available.length
                ? texts.clearSelection
                : texts.selectAll,
            onPressed: _busy
                ? null
                : () => setState(() {
                    if (_selected.length == available.length) {
                      _selected.clear();
                    } else {
                      _selected.addAll(available.map((item) => item.path));
                    }
                  }),
          ),
        if (_busy)
          ui.DashboardIconButton(
            glyph: ui.AppGlyphs.close,
            tooltip: texts.cancel,
            onPressed: _taskId == null
                ? null
                : () => widget.tasks.cancel(_taskId!),
          ),
      ],
      trailingAction: ui.DashboardIconButton(
        key: const ValueKey('shortcut-icon-repair'),
        glyph: ui.AppGlyphs.tools,
        tooltip: texts.shortcutIconRepair,
        onPressed: _busy || _selected.isEmpty ? null : _repair,
      ),
      body: Padding(
        padding: const EdgeInsets.only(top: ui.pageContentTopInset, bottom: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (scan != null) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: ui.generateGroup([
                  ui.DecorationListItem(
                    leading: const ui.GlyphIcon(ui.AppGlyphs.resources),
                    title: Text(
                      scan.directory,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      texts.shortcutIconSummary(
                        '${available.length}',
                        '${scan.skipped}',
                      ),
                    ),
                  ),
                ]),
              ),
              const SizedBox(height: 16),
            ],
            Expanded(
              child: ui.NullStatusSwitcher(
                isLoading: _busy && scan == null,
                isEmpty: items.isEmpty,
                isSearching: _query.isNotEmpty,
                nullStatus: ui.NullStatus(
                  label: scan == null
                      ? texts.shortcutIconInitial
                      : texts.shortcutIconNoIssues,
                  illustration: ui.NullStatusIllustration.data,
                  action: scan == null
                      ? ui.TonalButton(
                          label: texts.shortcutIconScan,
                          glyph: ui.AppGlyphs.refresh,
                          onPressed: _busy ? null : _scanDirectory,
                        )
                      : null,
                ),
                searchStatus: ui.NullStatus(
                  label: texts.noSearchResults,
                  illustration: ui.NullStatusIllustration.search,
                ),
                child: ListView.builder(
                  padding: ui.CommonScrollBar.pageContentPadding(
                    context,
                    horizontal: 16,
                  ),
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    final item = items[index];
                    final repaired = _repaired.contains(item.path);
                    final error = _failures[item.path];
                    void select() => setState(() {
                      if (!_selected.remove(item.path)) {
                        _selected.add(item.path);
                      }
                    });
                    return ui.ItemPositionProvider(
                      position: ui.ItemPosition.get(index, items.length),
                      child: ui.DecorationListItem(
                        key: ValueKey(
                          'shortcut-icon-${item.appId}-${item.name}',
                        ),
                        leading: ui.GlyphIcon(
                          repaired
                              ? ui.AppGlyphs.checkCircle
                              : ui.AppGlyphs.photos,
                        ),
                        title: Text(item.name),
                        subtitle: Text(
                          'AppID ${item.appId} · ${repaired
                              ? texts.completed
                              : item.reason == ShortcutIconIssue.missing
                              ? texts.shortcutIconMissing
                              : texts.shortcutIconInvalid}\n${item.path}',
                        ),
                        onPressed: _busy || repaired ? null : select,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (error != null)
                              IconButton(
                                tooltip: texts.details,
                                icon: const ui.GlyphIcon(ui.AppGlyphs.warning),
                                onPressed: () => ui.AppDialogs.alert(
                                  context,
                                  title: item.name,
                                  message: error,
                                ),
                              ),
                            ui.CommonCheckBox(
                              key: ValueKey(
                                'shortcut-icon-select-${item.path}',
                              ),
                              value: _selected.contains(item.path),
                              onChanged: _busy || repaired
                                  ? null
                                  : (_) => select(),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
