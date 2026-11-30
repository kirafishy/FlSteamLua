import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/task_center.dart';
import '../../ui/context.dart';
import '../../ui/localization.dart';
import '../../ui/ui.dart' as ui;
import '../library/file_recovery_sheet.dart';
import '../library/manifest_validation_feedback.dart';
import 'content_import_service.dart';
import 'content_resolver.dart';
import 'content_source_registry.dart';
import 'content_sources_page.dart';
import 'lua_import_summary.dart';
import '../store/store_service.dart';

class ContentImportDlcOption {
  const ContentImportDlcOption({
    required this.appId,
    required this.name,
    this.imageUrl = '',
  });

  final int appId;
  final String name;
  final String imageUrl;
}

Future<void> showLuaStructureSheet(
  BuildContext context, {
  required LuaImportSummary summary,
  required List<int> storeDlcIds,
  List<ContentImportDlcOption> dlcOptions = const [],
}) => ui.showPagedFormSheet<void>(
  context: context,
  builder: (_) => _LuaStructurePage(
    store: null,
    summary: summary,
    storeDlcIdsKnown: true,
    storeDlcIds: storeDlcIds,
    dlcOptions: dlcOptions,
  ),
);

Future<ContentImportResult?> showContentImportDialog(
  BuildContext context, {
  required ContentSourceRegistry registry,
  required ContentResolver resolver,
  required ContentImportService importer,
  required TaskCenter tasks,
  required int appId,
  required String gameName,
  String? initialLuaSourceId,
  List<ContentImportDlcOption> dlcOptions = const [],
  bool storeDlcIdsKnown = false,
  StoreService? store,
}) async {
  final result = await ui.showPagedFormSheet<ContentImportResult>(
    context: context,
    builder: (_) => ContentImportDialog(
      registry: registry,
      resolver: resolver,
      importer: importer,
      tasks: tasks,
      appId: appId,
      gameName: gameName,
      initialLuaSourceId: initialLuaSourceId,
      dlcOptions: dlcOptions,
      storeDlcIdsKnown: storeDlcIdsKnown,
      store: store,
    ),
  );
  if (result != null && result.written.isNotEmpty && context.mounted) {
    if (showLuaValidationFeedback(
      context,
      result.validationOutcome,
      gameName: gameName,
    )) {
      return result;
    }
    ui.showAppFeedback(
      context,
      context.l10n.luaImportReady(gameName),
      level: ui.MessageLevel.success,
      actionState: ui.MessageActionState(
        actionText: context.l10n.installWithSteam,
        action: () async {
          try {
            if (!await launchUrl(Uri.parse('steam://install/$appId'))) {
              throw StateError('Steam could not open the installation page');
            }
          } catch (error) {
            if (context.mounted) ui.showAppError(context, error);
          }
        },
      ),
    );
  }
  return result;
}

class ContentImportDialog extends StatefulWidget {
  const ContentImportDialog({
    super.key,
    required this.registry,
    required this.resolver,
    required this.importer,
    required this.tasks,
    required this.appId,
    required this.gameName,
    this.initialLuaSourceId,
    this.dlcOptions = const [],
    this.storeDlcIdsKnown = false,
    this.store,
  });
  final ContentSourceRegistry registry;
  final ContentResolver resolver;
  final ContentImportService importer;
  final TaskCenter tasks;
  final int appId;
  final String gameName;
  final String? initialLuaSourceId;
  final List<ContentImportDlcOption> dlcOptions;
  final bool storeDlcIdsKnown;
  final StoreService? store;

  @override
  State<ContentImportDialog> createState() => _ContentImportDialogState();
}

class _ContentImportDialogState extends State<ContentImportDialog> {
  String? _luaSource;
  String? _manifestSource;
  final _selectedDlcIds = <int>{};
  bool _pinManifests = false;
  bool _refreshMetadata = true;
  bool _overwrite = false;
  bool _busy = true;
  String? _taskId;
  ContentImportPreview? _preview;

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  bool _hasImportManifests(ContentSourceDefinition source) =>
      source.capabilities.contains(ContentCapability.manifestIds) ||
      source.capabilities.contains(ContentCapability.manifestFiles);

  List<ContentSourceDefinition> _manifestSourcesFor(
    ContentSourceDefinition? luaSource,
  ) => luaSource != null && _hasImportManifests(luaSource)
      ? [luaSource]
      : widget.registry.sources
            .where(
              (source) =>
                  source.enabled &&
                  !source.capabilities.contains(ContentCapability.lua) &&
                  _hasImportManifests(source),
            )
            .toList();

  Future<void> _initialize() async {
    try {
      await widget.registry.initialize();
      final luaSources = widget.registry.sources
          .where(
            (source) =>
                source.enabled &&
                source.capabilities.contains(ContentCapability.lua),
          )
          .toList();
      final remembered = widget.registry.importSelection();
      final readySources = luaSources
          .where((source) => source.configurationComplete)
          .toList();
      final requestedLua = luaSources
          .where((source) => source.id == widget.initialLuaSourceId)
          .firstOrNull;
      final rememberedLua =
          requestedLua ??
          luaSources
              .where((source) => source.id == remembered?.luaSourceId)
              .firstOrNull ??
          (readySources.length == 1 ? readySources.single : null);
      final manifestSource =
          rememberedLua != null && _hasImportManifests(rememberedLua)
          ? rememberedLua.id
          : _manifestSourcesFor(rememberedLua)
                .where((source) => source.id == remembered?.manifestSourceId)
                .firstOrNull
                ?.id;
      if (!mounted) return;
      setState(() {
        _luaSource = rememberedLua?.id;
        _manifestSource = manifestSource;
        _busy = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _busy = false);
        ui.showAppError(context, error);
      }
    }
  }

  void _changed(VoidCallback change) => setState(() {
    change();
    _preview = null;
    _overwrite = false;
  });

  void _rememberSelection() {
    unawaited(
      widget.registry.rememberImportSelection(
        ContentImportSelection(
          luaSourceId: _luaSource,
          manifestSourceId: _manifestSource,
        ),
      ),
    );
  }

  Future<void> _configureSource(String? id) async {
    await ui
        .sheetNavigatorOf(context)
        .push(
          ui.buildAppPageRoute(
            builder: (_) => ContentSourcesPage(
              registry: widget.registry,
              tasks: widget.tasks,
              initialSourceId: id,
              onImportLocal: () async {
                final selected = await FilePicker.platform.pickFiles(
                  allowMultiple: true,
                  type: FileType.custom,
                  allowedExtensions: const [
                    'lua',
                    'bin',
                    'manifest',
                    'zip',
                    '7z',
                    'rar',
                    'tar',
                    'tgz',
                    'gz',
                  ],
                );
                if (selected == null || !mounted) return;
                await showLocalContentImportDialog(
                  context,
                  resolver: widget.resolver,
                  importer: widget.importer,
                  tasks: widget.tasks,
                  paths: selected.paths.whereType<String>().toList(),
                );
              },
            ),
          ),
        );
    if (!mounted) return;
    await _initialize();
  }

  Future<void> _prepare() async {
    final sourceId = _luaSource;
    if (sourceId == null) return;
    setState(() {
      _busy = true;
      _preview = null;
    });
    try {
      final preview = await widget.tasks.run(context.l10n.previewContent, (
        task,
      ) async {
        _taskId = task.task.id;
        final bundle = await widget.resolver.resolve(
          widget.appId,
          ContentPlan(
            luaSourceId: sourceId,
            manifestSourceId: _manifestSource,
            dlcIds: Set.unmodifiable(_selectedDlcIds),
          ),
          pinManifests: _pinManifests,
          refreshMetadata: _refreshMetadata,
          task: task,
        );
        task.checkCancelled();
        return widget.importer.preview(bundle);
      }, appId: widget.appId);
      if (mounted) setState(() => _preview = preview);
    } catch (error) {
      if (mounted) {
        ui.showAppError(context, error);
      }
    } finally {
      _taskId = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _commit() async {
    final preview = _preview;
    if (preview == null) return;
    setState(() {
      _busy = true;
    });
    try {
      final result = await widget.tasks.run(context.l10n.importContent, (
        task,
      ) async {
        _taskId = task.task.id;
        return widget.importer.commit(
          preview,
          overwrite: _overwrite,
          task: task,
        );
      }, appId: widget.appId);
      if (mounted) Navigator.pop(context, result);
    } catch (error) {
      if (mounted) {
        ui.showAppError(context, error);
      }
    } finally {
      _taskId = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  LuaImportSummary? _luaSummaryFor(ContentImportPreview? preview) {
    final lua = preview?.bundle.lua;
    if (lua == null) return null;
    return LuaImportSummary.parse(
      source: utf8.decode(lua.bytes),
      targetAppId: widget.appId,
      storeDlcIds: widget.dlcOptions.map((option) => option.appId),
    );
  }

  Future<void> _pushDetail(WidgetBuilder builder) =>
      Navigator.of(context).push(ui.PagedSheetRoute<void>(builder: builder));

  Future<void> _openLuaStructure(ContentImportPreview preview) async {
    final summary = _luaSummaryFor(preview);
    if (summary == null) return;
    await _pushDetail(
      (_) => _LuaStructurePage(
        summary: summary,
        storeDlcIdsKnown: widget.storeDlcIdsKnown,
        storeDlcIds: widget.dlcOptions.map((option) => option.appId).toList(),
        dlcOptions: widget.dlcOptions,
        store: widget.store,
      ),
    );
  }

  Future<void> _openRawLua(ContentImportPreview preview) {
    final lua = preview.bundle.lua;
    if (lua == null) return Future.value();
    return _pushDetail((_) => _LuaSourcePage(source: utf8.decode(lua.bytes)));
  }

  Future<void> _openManifestCache(ContentImportPreview preview) => _pushDetail(
    (_) => _ManifestCachePage(
      entries: [
        for (final entry in preview.entries)
          if (entry.artifact.capability == ContentCapability.manifestFiles)
            entry,
      ],
    ),
  );

  Future<void> _openDlcSelection() async {
    final selected = await Navigator.of(context).push<Set<int>>(
      ui.PagedSheetRoute<Set<int>>(
        builder: (_) => _DlcSelectionPage(
          options: widget.dlcOptions,
          selected: _selectedDlcIds,
        ),
      ),
    );
    if (!mounted || selected == null) return;
    setState(() {
      _selectedDlcIds
        ..clear()
        ..addAll(selected);
      _preview = null;
      _overwrite = false;
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.registry,
    builder: (context, _) {
      final luaSources = widget.registry.sources
          .where(
            (s) => s.enabled && s.capabilities.contains(ContentCapability.lua),
          )
          .toList();
      final selectedLua = luaSources
          .where((s) => s.id == _luaSource)
          .firstOrNull;
      final manifestLocked =
          selectedLua != null && _hasImportManifests(selectedLua);
      final manifestSources = _manifestSourcesFor(selectedLua);
      final preview = _preview;
      final canSave =
          !_busy &&
          selectedLua != null &&
          selectedLua.configurationComplete &&
          (_manifestSource == null ||
              manifestSources.any(
                (source) =>
                    source.id == _manifestSource &&
                    source.configurationComplete,
              )) &&
          (preview == null || !preview.hasConflicts || _overwrite);
      return ui.FormPage(
        title: context.l10n.contentImport,
        actions: [
          ui.FormPageAction(
            glyph: ui.AppGlyphs.undo,
            tooltip: context.l10n.fileRecoveryTitle,
            onPressed: _busy
                ? null
                : () async {
                    final restored = await showFileRecoverySheet(
                      context: context,
                      library: widget.importer.library,
                      tasks: widget.tasks,
                      appId: widget.appId,
                    );
                    if (restored && mounted) setState(() => _preview = null);
                  },
          ),
        ],
        onSave: preview == null ? _prepare : _commit,
        saveLabel: preview == null
            ? context.l10n.previewContent
            : context.l10n.importContent,
        saving: _busy,
        canSave: canSave,
        onCancel: () {
          final id = _taskId;
          if (_busy && id != null) {
            widget.tasks.cancel(id);
          } else {
            Navigator.of(context).pop();
          }
        },
        children: [
          ui.generateSection(
            title: context.l10n.game,
            items: [
              ui.FormRow(
                title: context.l10n.game,
                trailing: Text(widget.gameName),
              ),
              ui.FormRow(title: 'AppID', trailing: Text('${widget.appId}')),
            ],
          ),
          if (luaSources.isEmpty && !_busy)
            ui.ListFooter(text: context.l10n.contentImportNoLuaSource),
          ui.generateSection(
            title: context.l10n.contentSources,
            items: [
              ui.FormRowSelect<String>(
                key: const ValueKey('content-import-lua-source'),
                title: context.l10n.luaContentSource,
                value: selectedLua?.id,
                options: [
                  for (final source in luaSources)
                    (
                      source.id,
                      source.configurationComplete
                          ? source.name
                          : context.l10n.sourceNeedsConfiguration(source.name),
                    ),
                ],
                enabled: !_busy,
                onChanged: (value) {
                  _changed(() {
                    _luaSource = value;
                    final source = luaSources.firstWhere(
                      (source) => source.id == value,
                    );
                    if (_hasImportManifests(source)) {
                      _manifestSource = source.id;
                    } else if (!_manifestSourcesFor(
                      source,
                    ).any((source) => source.id == _manifestSource)) {
                      _manifestSource = null;
                    }
                  });
                  _rememberSelection();
                },
              ),
              ui.FormRowSelect<String>(
                key: const ValueKey('content-import-manifest-source'),
                title: context.l10n.manifestContentSource,
                value: _manifestSource ?? '',
                options: [
                  if (!manifestLocked) ('', context.l10n.noManifestSource),
                  for (final source in manifestSources)
                    (
                      source.id,
                      source.configurationComplete
                          ? source.name
                          : context.l10n.sourceNeedsConfiguration(source.name),
                    ),
                ],
                enabled: !_busy && !manifestLocked,
                onChanged: manifestLocked
                    ? null
                    : (value) {
                        _changed(() {
                          _manifestSource = value == '' ? null : value;
                        });
                        _rememberSelection();
                      },
              ),
            ],
          ),
          ui.generateSection(
            items: [
              ui.DecorationListItem(
                key: const ValueKey('import-configure-source'),
                leading: const ui.GlyphIcon(ui.AppGlyphs.settings),
                title: Text(
                  selectedLua?.configurationComplete == false
                      ? context.l10n.sourceNeedsConfiguration(selectedLua!.name)
                      : context.l10n.configureContentSources,
                ),
                trailing: const ui.GlyphIcon(ui.AppGlyphs.chevronForward),
                onPressed: _busy
                    ? null
                    : () => _configureSource(
                        selectedLua?.configurationComplete == false
                            ? selectedLua?.id
                            : null,
                      ),
              ),
              if (!manifestLocked &&
                  _manifestSource != null &&
                  manifestSources.any(
                    (source) =>
                        source.id == _manifestSource &&
                        !source.configurationComplete,
                  ))
                ui.DecorationListItem(
                  title: Text(context.l10n.configureManifestSource),
                  onPressed: _busy
                      ? null
                      : () => _configureSource(_manifestSource),
                  trailing: const ui.GlyphIcon(ui.AppGlyphs.chevronForward),
                ),
            ],
          ),
          if (widget.dlcOptions.isNotEmpty &&
              selectedLua?.kind == ContentSourceKind.subscription)
            ui.generateSection(
              title: context.l10n.includeDlc,
              items: [
                ui.DecorationListItem(
                  key: const ValueKey('content-import-dlc-selection'),
                  leading: const ui.GlyphIcon(ui.AppGlyphs.dataUsage),
                  title: Text(context.l10n.contentImportDlcSelection),
                  subtitle: Text(
                    context.l10n.contentImportDlcSelectionSummary(
                      _selectedDlcIds.length,
                      widget.dlcOptions.length,
                    ),
                  ),
                  trailing: const ui.GlyphIcon(ui.AppGlyphs.chevronForward),
                  onPressed: _busy ? null : _openDlcSelection,
                ),
              ],
            ),
          ui.generateSection(
            title: context.l10n.advanced,
            items: [
              ui.FormRowSwitch(
                title: context.l10n.pinManifestVersions,
                value: _pinManifests,
                onChanged: _busy
                    ? null
                    : (value) => _changed(() => _pinManifests = value),
              ),
              if (selectedLua?.kind == ContentSourceKind.subscription)
                ui.FormRowSwitch(
                  title: context.l10n.refreshContentMetadata,
                  value: _refreshMetadata,
                  onChanged: _busy
                      ? null
                      : (value) => _changed(() => _refreshMetadata = value),
                ),
            ],
          ),
          if (preview != null) ...[
            ui.generateSection(
              title: context.l10n.contentPreview,
              items: [
                ui.DecorationListItem(
                  key: const ValueKey('content-import-files'),
                  leading: const ui.GlyphIcon(ui.AppGlyphs.resources),
                  title: Text(context.l10n.contentImportFiles),
                  subtitle: Text(
                    context.l10n.contentImportFilesCount(
                      preview.entries.length,
                    ),
                  ),
                  trailing: const ui.GlyphIcon(ui.AppGlyphs.chevronForward),
                  onPressed: () => _pushDetail(
                    (_) => _ImportFilesPage(
                      entries: preview.entries,
                      overwrite: _overwrite,
                    ),
                  ),
                ),
              ],
            ),
            if (preview.hasConflicts)
              ui.generateSection(
                items: [
                  ui.FormRowSwitch(
                    key: const ValueKey('content-import-replace'),
                    title: context.l10n.contentImportReplace,
                    value: _overwrite,
                    onChanged: _busy
                        ? null
                        : (value) => setState(() => _overwrite = value),
                  ),
                ],
              ),
            if (preview.bundle.lua != null)
              ui.generateSection(
                title: context.l10n.contentImportLuaStructure,
                items: [
                  ui.DecorationListItem(
                    key: const ValueKey('content-import-lua-structure'),
                    leading: const ui.GlyphIcon(ui.AppGlyphs.dataUsage),
                    title: Text(context.l10n.contentImportLuaStructure),
                    subtitle: Text(
                      context.l10n.contentImportLuaCommandCount(
                        _luaSummaryFor(preview)?.commands.length ?? 0,
                      ),
                    ),
                    trailing: const ui.GlyphIcon(ui.AppGlyphs.chevronForward),
                    onPressed: () => _openLuaStructure(preview),
                  ),
                  ui.DecorationListItem(
                    key: const ValueKey('content-import-lua-raw'),
                    leading: const ui.GlyphIcon(ui.AppGlyphs.code),
                    title: Text(context.l10n.contentImportRawLua),
                    trailing: const ui.GlyphIcon(ui.AppGlyphs.chevronForward),
                    onPressed: () => _openRawLua(preview),
                  ),
                ],
              ),
            if (preview.bundle.manifestFiles.isNotEmpty)
              ui.generateSection(
                title: context.l10n.contentImportManifestCache,
                items: [
                  ui.DecorationListItem(
                    key: const ValueKey('content-import-manifest-cache'),
                    leading: const ui.GlyphIcon(ui.AppGlyphs.resources),
                    title: Text(context.l10n.contentImportManifestCache),
                    subtitle: Text(
                      context.l10n.contentImportManifestCacheNote,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const ui.GlyphIcon(ui.AppGlyphs.chevronForward),
                    onPressed: () => _openManifestCache(preview),
                  ),
                ],
              ),
          ],
        ],
      );
    },
  );
}

class _LuaStructurePage extends StatefulWidget {
  const _LuaStructurePage({
    required this.store,
    required this.summary,
    required this.storeDlcIdsKnown,
    required this.storeDlcIds,
    required this.dlcOptions,
  });

  final StoreService? store;
  final LuaImportSummary summary;
  final bool storeDlcIdsKnown;
  final List<int> storeDlcIds;
  final List<ContentImportDlcOption> dlcOptions;

  @override
  State<_LuaStructurePage> createState() => _LuaStructurePageState();
}

class _LuaStructurePageState extends State<_LuaStructurePage> {
  late final Future<List<StoreGame>>? _storeDlcDetails = _loadStoreDlcDetails();

  Future<List<StoreGame>>? _loadStoreDlcDetails() {
    final store = widget.store;
    if (store == null) return null;
    final knownIds = widget.storeDlcIds.toSet();
    final ids = widget.summary.dlcIds
        .where(knownIds.contains)
        .toList(growable: false);
    if (ids.isEmpty) return null;
    return store.detailsForIds(ids);
  }

  Widget _buildPage(BuildContext context, List<StoreGame> fetchedDlc) {
    final comparison = compareLuaStoreDlc(
      summary: widget.summary,
      knownDlcIds: widget.storeDlcIds,
    );
    final detailsById = <int, ContentImportDlcOption>{
      for (final option in widget.dlcOptions) option.appId: option,
      for (final game in fetchedDlc)
        game.appId: ContentImportDlcOption(
          appId: game.appId,
          name: game.name,
          imageUrl: game.headerImage,
        ),
    };
    final targetApps = widget.summary.apps.where(
      (app) => app.role == LuaImportAppRole.target,
    );
    final dlcApps = widget.summary.apps.where(
      (app) => app.role == LuaImportAppRole.dlc,
    );
    final otherApps = widget.summary.apps.where(
      (app) => app.role == LuaImportAppRole.other,
    );

    Widget keyStatus(int appId) => ui.MetaChip(
      label:
          widget.summary.commands.any(
            (command) =>
                command.kind == LuaImportCommandKind.addAppId &&
                command.appId == appId &&
                command.value?.isNotEmpty == true,
          )
          ? context.l10n.contentImportKeyPresent
          : context.l10n.contentImportKeyAbsent,
    );

    return ui.FormPage(
      title: context.l10n.contentImportLuaStructure,
      onBack: () => Navigator.of(context).pop(),
      onSave: () => Navigator.of(context).pop(),
      onCancel: () => Navigator.of(context).pop(),
      showActions: false,
      children: [
        ui.generateSection(
          title: context.l10n.contentImportTargetApp,
          items: [
            for (final app in targetApps)
              ui.DecorationListItem(
                key: ValueKey('lua-structure-target-${app.appId}'),
                title: Text(context.l10n.contentImportAppIdLabel(app.appId)),
                trailing: keyStatus(app.appId),
              ),
          ],
        ),
        ui.generateSection(
          title: context.l10n.contentImportDlcRecords,
          items: [
            for (final app in dlcApps)
              ui.DecorationListItem(
                key: ValueKey('lua-structure-dlc-${app.appId}'),
                leading: ui.AppImage(
                  url: detailsById[app.appId]?.imageUrl ?? '',
                  width: 40,
                  height: 24,
                  borderRadius: BorderRadius.circular(6),
                ),
                title: Text(
                  detailsById[app.appId]?.name ??
                      context.l10n.contentImportAppIdLabel(app.appId),
                ),
                subtitle: Text(context.l10n.contentImportAppIdLabel(app.appId)),
                trailing: keyStatus(app.appId),
              ),
            if (dlcApps.isEmpty) ui.ListFooter(text: context.l10n.none),
          ],
        ),
        ui.generateSection(
          title: context.l10n.contentImportOtherAppRecords,
          items: [
            for (final app in otherApps)
              ui.DecorationListItem(
                key: ValueKey('lua-structure-other-${app.appId}'),
                title: Text(context.l10n.contentImportAppIdLabel(app.appId)),
                trailing: keyStatus(app.appId),
              ),
            if (otherApps.isEmpty) ui.ListFooter(text: context.l10n.none),
          ],
        ),
        ui.generateSection(
          title: context.l10n.contentImportTokenRecords,
          items: [
            for (final token in widget.summary.tokenRecords)
              ui.FormRow(
                title: context.l10n.contentImportTokenRecordInfo(token.appId),
              ),
            if (widget.summary.tokenRecords.isEmpty)
              ui.ListFooter(text: context.l10n.none),
          ],
        ),
        ui.generateSection(
          title: context.l10n.contentImportManifestPins,
          items: [
            for (final pin in widget.summary.manifestPins)
              ui.FormRow(
                title: context.l10n.contentImportManifestIdentity(
                  pin.appId,
                  pin.value!,
                ),
                trailing: pin.buildId == null
                    ? null
                    : Text(
                        context.l10n.contentImportManifestBuildId(pin.buildId!),
                      ),
              ),
            if (widget.summary.manifestPins.isEmpty)
              ui.ListFooter(text: context.l10n.none),
          ],
        ),
        ui.generateSection(
          title: context.l10n.contentImportStoreComparison,
          items: [
            if (!widget.storeDlcIdsKnown)
              ui.ListFooter(text: context.l10n.contentImportStoreDlcUnavailable)
            else if (comparison.missingStoreDlcIds.isEmpty)
              ui.ListFooter(text: context.l10n.contentImportNoStoreMissingDlc)
            else
              for (final id in comparison.missingStoreDlcIds)
                ui.FormRow(
                  title: '$id',
                  trailing: Text(context.l10n.contentImportStoreMissingDlc),
                ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final details = _storeDlcDetails;
    if (details == null) return _buildPage(context, const []);
    return FutureBuilder<List<StoreGame>>(
      future: details,
      builder: (context, snapshot) =>
          _buildPage(context, snapshot.data ?? const []),
    );
  }
}

class _LuaSourcePage extends StatelessWidget {
  const _LuaSourcePage({required this.source});

  final String source;

  @override
  Widget build(BuildContext context) => ui.FormPage(
    title: context.l10n.contentImportRawLua,
    onBack: () => Navigator.of(context).pop(),
    onSave: () => Navigator.of(context).pop(),
    onCancel: () => Navigator.of(context).pop(),
    showActions: false,
    children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: SelectableText(
          source,
          style: const TextStyle(fontFamily: 'JetBrainsMono', fontSize: 12),
        ),
      ),
    ],
  );
}

class _ManifestCachePage extends StatelessWidget {
  const _ManifestCachePage({required this.entries});

  final List<ContentImportEntry> entries;

  @override
  Widget build(BuildContext context) => ui.FormPage(
    title: context.l10n.contentImportManifestCache,
    onBack: () => Navigator.of(context).pop(),
    onSave: () => Navigator.of(context).pop(),
    onCancel: () => Navigator.of(context).pop(),
    showActions: false,
    children: [
      ui.ListFooter(text: context.l10n.contentImportManifestCacheNote),
      ui.generateSection(
        title: context.l10n.contentImportManifestCache,
        items: [
          for (final entry in entries)
            ui.FormRow(
              title:
                  entry.artifact.depotId == null ||
                      entry.artifact.manifestId == null
                  ? entry.artifact.filename
                  : context.l10n.contentImportManifestIdentity(
                      entry.artifact.depotId!,
                      entry.artifact.manifestId!,
                    ),
              trailing: Text(
                entry.isIdentical
                    ? context.l10n.contentImportCacheMatches
                    : entry.exists
                    ? context.l10n.contentImportCacheConflict
                    : context.l10n.contentImportCacheWillWrite,
              ),
            ),
        ],
      ),
    ],
  );
}

class _ImportFilesPage extends StatelessWidget {
  const _ImportFilesPage({required this.entries, required this.overwrite});

  final List<ContentImportEntry> entries;
  final bool overwrite;

  String _status(BuildContext context, ContentImportEntry entry) {
    if (entry.isIdentical) return context.l10n.contentImportCacheMatches;
    if (entry.exists) {
      return overwrite
          ? context.l10n.fileWillBeBackedUpAndReplaced
          : context.l10n.fileExistsChooseReplace;
    }
    return entry.artifact.capability == ContentCapability.lua
        ? context.l10n.contentImportLuaFile
        : context.l10n.manifestFiles;
  }

  @override
  Widget build(BuildContext context) => ui.FormPage(
    title: context.l10n.contentImportFiles,
    onBack: () => Navigator.of(context).pop(),
    onSave: () => Navigator.of(context).pop(),
    onCancel: () => Navigator.of(context).pop(),
    showActions: false,
    children: [
      ui.generateSection(
        title: context.l10n.contentImportFiles,
        items: [
          for (final entry in entries)
            ui.DecorationListItem(
              leading: ui.GlyphIcon(
                entry.artifact.capability == ContentCapability.lua
                    ? ui.AppGlyphs.code
                    : ui.AppGlyphs.resources,
              ),
              title: SelectableText(entry.path),
              subtitle: Text(_status(context, entry)),
            ),
        ],
      ),
    ],
  );
}

class _DlcSelectionPage extends StatefulWidget {
  const _DlcSelectionPage({required this.options, required this.selected});

  final List<ContentImportDlcOption> options;
  final Set<int> selected;

  @override
  State<_DlcSelectionPage> createState() => _DlcSelectionPageState();
}

class _DlcSelectionPageState extends State<_DlcSelectionPage> {
  late final Set<int> _selected = {...widget.selected};

  bool get _allSelected =>
      widget.options.isNotEmpty && _selected.length == widget.options.length;

  void _toggleAll() => setState(() {
    if (_allSelected) {
      _selected.clear();
    } else {
      _selected.addAll(widget.options.map((option) => option.appId));
    }
  });

  @override
  Widget build(BuildContext context) => ui.FormPage(
    title: context.l10n.contentImportDlcSelection,
    onBack: () => Navigator.of(context).pop(),
    onSave: () => Navigator.of(context).pop(Set<int>.unmodifiable(_selected)),
    onCancel: () => Navigator.of(context).pop(),
    saveLabel: context.l10n.done,
    children: [
      ui.generateSection(
        items: [
          ui.FormRow(
            title: context.l10n.selectAll,
            onPressed: _toggleAll,
            trailing: ui.CommonCheckBox(
              value: _allSelected,
              isCircle: true,
              onChanged: (_) => _toggleAll(),
            ),
          ),
          for (final option in widget.options)
            ui.FormRow(
              title: option.name,
              onPressed: () => setState(() {
                if (!_selected.add(option.appId)) {
                  _selected.remove(option.appId);
                }
              }),
              trailing: ui.CommonCheckBox(
                value: _selected.contains(option.appId),
                isCircle: true,
                onChanged: (_) => setState(() {
                  if (!_selected.add(option.appId)) {
                    _selected.remove(option.appId);
                  }
                }),
              ),
            ),
        ],
      ),
    ],
  );
}

Future<List<ContentImportResult>?> showLocalContentImportDialog(
  BuildContext context, {
  required ContentResolver resolver,
  required ContentImportService importer,
  required TaskCenter tasks,
  required List<String> paths,
}) => ui.showFormSheet<List<ContentImportResult>>(
  context: context,
  builder: (_) => LocalContentImportDialog(
    resolver: resolver,
    importer: importer,
    tasks: tasks,
    paths: paths,
  ),
);

class LocalContentImportDialog extends StatefulWidget {
  const LocalContentImportDialog({
    super.key,
    required this.resolver,
    required this.importer,
    required this.tasks,
    required this.paths,
  });
  final ContentResolver resolver;
  final ContentImportService importer;
  final TaskCenter tasks;
  final List<String> paths;
  @override
  State<LocalContentImportDialog> createState() =>
      _LocalContentImportDialogState();
}

class _LocalContentImportDialogState extends State<LocalContentImportDialog> {
  final List<ContentImportPreview> _previews = [];
  final Map<int, ContentImportResult> _results = {};
  final Map<int, String> _failures = {};
  bool _busy = true;
  bool _overwrite = false;
  String? _taskId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _prepare();
    });
  }

  Future<void> _prepare() async {
    final l10n = context.l10n;
    try {
      await widget.tasks.run(context.l10n.previewContent, (task) async {
        _taskId = task.task.id;
        final games = await widget.resolver.discoverLocalGames(
          widget.paths,
          task: task,
        );
        if (games.isEmpty) {
          throw FormatException(l10n.contentImportNoLocalLua);
        }
        for (final appId in games) {
          task.checkCancelled();
          final bundle = await widget.resolver.resolveLocal(
            appId,
            widget.paths,
            task: task,
          );
          _previews.add(await widget.importer.preview(bundle));
        }
      });
    } on TaskCancelled {
      _previews.clear();
    } catch (error) {
      _previews.clear();
      if (mounted) {
        ui.showAppError(context, error);
      }
    } finally {
      _taskId = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _commit() async {
    setState(() {
      _busy = true;
    });
    try {
      await widget.tasks.run(context.l10n.importContent, (task) async {
        _taskId = task.task.id;
        for (final preview in _previews.where(
          (p) => !_results.containsKey(p.bundle.appId),
        )) {
          task.checkCancelled();
          try {
            final result = await widget.importer.commit(
              preview,
              overwrite: _overwrite,
              task: task,
            );
            _results[preview.bundle.appId] = result;
            _failures.remove(preview.bundle.appId);
            if (mounted) {
              final appId = preview.bundle.appId;
              final gameName = widget.importer.library.games
                  .where((game) => game.appId == appId)
                  .firstOrNull
                  ?.name;
              showLuaValidationFeedback(
                context,
                result.validationOutcome,
                gameName: gameName ?? 'AppID $appId',
              );
            }
          } on TaskCancelled {
            rethrow;
          } catch (error) {
            _failures[preview.bundle.appId] = '$error';
          }
          if (mounted) setState(() {});
        }
        if (_failures.isNotEmpty) {
          throw StateError(
            _failures.entries
                .map((entry) => 'AppID ${entry.key}: ${entry.value}')
                .join('\n'),
          );
        }
      });
      if (_failures.isEmpty && mounted) {
        Navigator.pop(context, _results.values.toList());
      }
    } catch (error) {
      if (mounted) {
        ui.showAppError(context, error);
      }
    } finally {
      _taskId = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final canSave =
        !_busy &&
        _previews.isNotEmpty &&
        (!_previews.any((preview) => preview.hasConflicts) || _overwrite);
    return ui.FormPage(
      title: context.l10n.importLocalContent,
      actions: [
        ui.FormPageAction(
          glyph: ui.AppGlyphs.undo,
          tooltip: context.l10n.fileRecoveryTitle,
          onPressed: _busy
              ? null
              : () async {
                  final restored = await showFileRecoverySheet(
                    context: context,
                    library: widget.importer.library,
                    tasks: widget.tasks,
                  );
                  if (restored && mounted) {
                    setState(() {
                      _busy = true;
                      _previews.clear();
                      _results.clear();
                      _failures.clear();
                    });
                    await _prepare();
                  }
                },
        ),
      ],
      onSave: _commit,
      saveLabel: context.l10n.importContent,
      saving: _busy,
      canSave: canSave,
      onCancel: () {
        final id = _taskId;
        if (_busy && id != null) {
          widget.tasks.cancel(id);
        } else {
          Navigator.pop(
            context,
            _results.isEmpty ? null : _results.values.toList(),
          );
        }
      },
      children: [
        ui.ListFooter(text: context.l10n.contentImportPerGame),
        for (final path in widget.paths) ui.ListFooter(text: path),
        for (final preview in _previews)
          ui.CollapsibleSection(
            label: 'AppID ${preview.bundle.appId}',
            itemCount:
                preview.entries.length +
                (_failures[preview.bundle.appId] == null ? 0 : 1),
            initiallyExpanded: _previews.length == 1,
            itemBuilder: (context, index) {
              if (index < preview.entries.length) {
                final entry = preview.entries[index];
                return ui.DecorationListItem(
                  leading: ui.GlyphIcon(
                    _results[preview.bundle.appId]?.wroteLua == true
                        ? ui.AppGlyphs.checkCircle
                        : entry.exists
                        ? ui.AppGlyphs.sync
                        : ui.AppGlyphs.code,
                  ),
                  title: SelectableText(entry.path),
                  subtitle: Text(
                    entry.exists
                        ? (_overwrite
                              ? context.l10n.fileWillBeBackedUpAndReplaced
                              : context.l10n.fileExistsChooseReplace)
                        : context.l10n.manifestFiles,
                  ),
                );
              }
              return ui.DecorationListItem(
                leading: ui.GlyphIcon(
                  ui.AppGlyphs.error,
                  color: context.colorScheme.error,
                ),
                title: SelectableText(_failures[preview.bundle.appId]!),
              );
            },
          ),
        if (_previews.any((preview) => preview.hasConflicts))
          ui.generateSection(
            items: [
              ui.FormRowSwitch(
                title: context.l10n.contentImportReplace,
                value: _overwrite,
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _overwrite = value),
              ),
            ],
          ),
      ],
    );
  }
}
