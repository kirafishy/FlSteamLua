import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/feedback.dart' as appui;
import 'package:fl_steam_lua/app/presentation/dialogs.dart' as appui;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../core/task_center.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import 'patching_service.dart';

Future<void> showPatchFilesSheet(
  BuildContext context, {
  required PatchingService service,
  required TaskCenter tasks,
  required PatchTarget target,
  required ManagedPatchInstallation installation,
}) => ui.showModalSideSheet<void>(
  context: context,
  builder: (_) => _PatchFilesSheet(
    service: service,
    tasks: tasks,
    target: target,
    installation: installation,
  ),
);

/// File-status adapter of FlClash's searchable SelectionSheet grouped rows.
class _PatchFilesSheet extends StatefulWidget {
  const _PatchFilesSheet({
    required this.service,
    required this.tasks,
    required this.target,
    required this.installation,
  });

  final PatchingService service;
  final TaskCenter tasks;
  final PatchTarget target;
  final ManagedPatchInstallation installation;

  @override
  State<_PatchFilesSheet> createState() => _PatchFilesSheetState();
}

class _PatchFilesSheetState extends State<_PatchFilesSheet> {
  final _scroll = ScrollController();
  late final _search = flapp.AppBarSearchState(
    onSearch: (value) => setState(() => _query = value.trim().toLowerCase()),
  );
  PatchFilesSnapshot? _snapshot;
  Object? _error;
  String _query = '';
  bool _loading = true;
  bool _changing = false;
  bool get _busy => _loading || _changing;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final snapshot = await widget.service.inspectFiles(
        widget.target,
        widget.installation.id,
      );
      if (mounted) setState(() => _snapshot = snapshot);
    } catch (error) {
      if (mounted) {
        setState(() {
          _snapshot = null;
          _error = error;
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _change(PatchManagedFile file, PatchFileAction action) async {
    if (_busy) return;
    setState(() => _changing = true);
    final texts = context.l10n;
    final restore = action == PatchFileAction.restore;
    final title = restore ? texts.patchRestoreFile : texts.patchReapplyFile;
    var attempted = false;
    try {
      final plan = await widget.service.prepareFileChange(_snapshot!, {
        file.path,
      }, action);
      if (!mounted) return;
      if (plan.paths.isEmpty) {
        appui.showAppFeedback(
          context,
          texts.patchRestoreIncomplete,
          level: flapp.MessageLevel.warning,
        );
        await _refresh();
        return;
      }
      final accepted = await appui.AppDialogs.confirm(
        context,
        title: title,
        message: restore
            ? texts.patchRestoreFileConfirmation(file.path)
            : texts.patchReapplyFileConfirmation(file.path),
      );
      if (accepted != true || !mounted) return;
      attempted = true;
      await widget.tasks.run(title, (task) async {
        final cleanupPending = await widget.service.executeFileChange(
          plan,
          context: task,
        );
        if (cleanupPending) await widget.service.recover(widget.target);
        task.report(texts.patchFileChanged, 1);
      }, appId: widget.target.appId);
      if (mounted) {
        if (plan.preservedFiles.isNotEmpty) {
          appui.showAppFeedback(
            context,
            texts.patchRestoreIncomplete,
            level: flapp.MessageLevel.warning,
          );
        } else {
          appui.showAppSuccess(context, texts.patchFileChanged);
        }
      }
    } catch (error) {
      if (mounted) appui.showAppError(context, error);
    } finally {
      if (mounted) {
        if (attempted) await _refresh();
        if (mounted) setState(() => _changing = false);
      }
    }
  }

  String _stateLabel(PatchManagedFileState state) => switch (state) {
    PatchManagedFileState.patched => context.l10n.patchFileStatePatched,
    PatchManagedFileState.original => context.l10n.patchFileStateOriginal,
    PatchManagedFileState.modified => context.l10n.patchFileStateModified,
    PatchManagedFileState.missing => context.l10n.patchFileStateMissing,
    PatchManagedFileState.preserved => context.l10n.patchFileStatePreserved,
    PatchManagedFileState.overridden => context.l10n.patchFileStateOverridden,
  };

  Widget _fileRow(PatchManagedFile file, int index, int length) =>
      ui.ItemPositionProvider(
        key: ValueKey('patch-file-${file.path}'),
        position: ui.ItemPosition.get(index, length),
        child: ui.DecorationListItem(
          leading: ui.GlyphIcon(switch (file.state) {
            PatchManagedFileState.patched => flapp.AppGlyphs.verified,
            PatchManagedFileState.original => flapp.AppGlyphs.undo,
            PatchManagedFileState.modified ||
            PatchManagedFileState.missing => flapp.AppGlyphs.warning,
            PatchManagedFileState.preserved => flapp.AppGlyphs.info,
            PatchManagedFileState.overridden => flapp.AppGlyphs.layers,
          }, size: 20),
          title: Tooltip(
            message: file.path,
            child: Text(
              file.path,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          subtitle: Text(_stateLabel(file.state)),
          trailing: ui.TonalButtonGroup(
            size: ui.TonalButtonSize.compact,
            children: [
              IconButton(
                key: ValueKey('patch-restore-${file.path}'),
                tooltip: context.l10n.patchRestoreFile,
                onPressed: !_busy && file.canRestore
                    ? () => _change(file, PatchFileAction.restore)
                    : null,
                icon: const ui.GlyphIcon(flapp.AppGlyphs.undo),
              ),
              IconButton(
                key: ValueKey('patch-reapply-${file.path}'),
                tooltip: context.l10n.patchReapplyFile,
                onPressed: !_busy && file.canReapply
                    ? () => _change(file, PatchFileAction.reapply)
                    : null,
                icon: const ui.GlyphIcon(flapp.AppGlyphs.layers),
              ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final texts = context.l10n;
    final installation = _snapshot?.installation ?? widget.installation;
    final files = (_snapshot?.files ?? <PatchManagedFile>[])
        .where(
          (file) =>
              file.path.toLowerCase().contains(_query) ||
              _stateLabel(file.state).toLowerCase().contains(_query),
        )
        .toList();
    return flapp.SideSheetScaffold(
      title: texts.patchManageFiles,
      searchState: _search,
      actions: [
        flapp.SideSheetHeaderButton(
          key: const ValueKey('patch-files-refresh'),
          tooltip: texts.refresh,
          onPressed: _busy ? null : _refresh,
          icon: const ui.GlyphIcon(flapp.AppGlyphs.refresh),
        ),
      ],
      body: ui.NullStatusSwitcher(
        isLoading: _loading,
        isEmpty: _error != null || files.isEmpty,
        isSearching: _error == null && _query.isNotEmpty,
        searchStatus: ui.NullStatus(
          label: texts.noSearchResults,
          illustration: flapp.AppIllustration.search,
        ),
        nullStatus: ui.NullStatus(
          label: _error == null
              ? texts.patchNoManagedFiles
              : texts.patchFilesInspectFailed,
          description: _error?.toString(),
          illustration: _error == null
              ? flapp.AppIllustration.data
              : flapp.AppIllustration.error,
          action: _error == null
              ? null
              : ui.TonalButton(
                  label: texts.retry,
                  onPressed: _busy ? null : _refresh,
                ),
        ),
        child: ui.Scrollbar(
          controller: _scroll,
          child: ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(
              16,
              flapp.SideSheetScaffold.headerHeight + 16,
              16,
              24,
            ),
            itemCount: files.length + 2,
            itemBuilder: (context, index) {
              if (index == 0) {
                return ui.generateSection(
                  items: [
                    ui.DecorationListItem(
                      title: Text(installation.label ?? installation.kind),
                      subtitle: Text(
                        '${texts.gameBuildVersion(installation.gameVersion)}'
                        ' · ${texts.patchFileCount('${_snapshot?.files.length ?? 0}')}\n'
                        '${installation.installedAt.toLocal().toString().split('.').first}',
                      ),
                    ),
                  ],
                );
              }
              if (index == 1) return const ui.ListSectionGap();
              return _fileRow(files[index - 2], index - 2, files.length);
            },
          ),
        ),
      ),
    );
  }
}
