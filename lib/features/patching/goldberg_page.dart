import 'dart:convert';

import 'package:path/path.dart' as p;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/app_paths.dart';
import '../../core/game_entry.dart';
import '../../core/settings_store.dart';
import '../../core/task_center.dart';
import '../../ui/localization.dart';
import '../../ui/ui.dart' as ui;
import '../library/local_game_picker.dart';
import 'emulator_service.dart';
import 'goldberg_config.dart';
import 'patching_service.dart';
import 'patch_operation_sheet.dart';
import 'patch_files_sheet.dart';

class GoldbergPage extends StatefulWidget {
  const GoldbergPage({
    super.key,
    required this.paths,
    required this.settings,
    required this.tasks,
    required this.game,
    required this.patching,
    required this.emulator,
    required this.goldberg,
  });

  final AppPaths paths;
  final SettingsStore settings;
  final TaskCenter tasks;
  final GameEntry game;
  final PatchingService patching;
  final EmulatorService emulator;
  final GoldbergConfigService goldberg;

  @override
  State<GoldbergPage> createState() => _GoldbergPageState();
}

class _GoldbergPageState extends State<GoldbergPage> {
  PatchingService get _patching => widget.patching;
  GoldbergConfigService get _goldberg => widget.goldberg;
  EmulatorService get _emulator => widget.emulator;
  GoldbergConfig _config = GoldbergConfig();
  String? _cachedVersion;
  List<ManagedPatchInstallation> _installations = const [];
  List<String> _apiDirectories = const [];
  String _apiDirectory = '.';
  void Function(VoidCallback)? _updateForm;
  String _dlcIdsInput = '';
  String _depotIdsInput = '';
  int _loadGeneration = 0;
  bool _busy = false;

  String get _directory => widget.game.installPath ?? '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    if (_directory.isEmpty) {
      if (mounted) {
        ui.showAppError(
          context,
          FormatException(context.l10n.gameDirectoryUnavailable),
        );
      }
      return;
    }
    try {
      final target = await _patching.resolveTarget(widget.game);
      await _patching.recover(target);
      final dlls = await _emulator.deploymentTargets(_directory);
      final directories = dlls.map(p.dirname).toSet().toList()..sort();
      final apiDirectory =
          directories.isNotEmpty && !directories.contains(_apiDirectory)
          ? directories.first
          : _apiDirectory;
      final loaded = await _goldberg.load(p.join(_directory, apiDirectory));
      final version = await _emulator.installedVersion();
      final installations = await _patching.installedPatches(
        _directory,
        appId: widget.game.appId,
      );
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _apiDirectory = apiDirectory;
        _config = loaded.config;
        if (_config.appId.isEmpty) _config.appId = '${widget.game.appId}';
        _cachedVersion = version;
        _apiDirectories = directories;
        _installations = installations;
      });
      if (loaded.warnings.isNotEmpty && mounted) {
        ui.showAppFeedback(
          context,
          loaded.warnings.join('\n'),
          level: ui.MessageLevel.warning,
        );
      }
    } catch (error) {
      if (mounted && generation == _loadGeneration) {
        ui.showAppError(context, error);
      }
    }
  }

  Future<void> _run(
    String title,
    Future<void> Function(TaskContext task) action,
  ) async {
    setState(() {
      _busy = true;
    });
    try {
      await widget.tasks.run(title, action, appId: widget.game.appId);
      if (mounted) await _load();
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String message) async =>
      await ui.AppDialogs.confirm(context, title: title, message: message) ??
      false;

  Future<void> _download() async {
    final texts = context.l10n;
    setState(() {
      _busy = true;
    });
    try {
      final release = await _emulator.latestRelease();
      if (!mounted ||
          !await _confirm(
            texts.downloadEmulator,
            '${release.version}\n${release.filename}\n'
            '${(release.size / 1048576).toStringAsFixed(1)} MiB\n'
            '${release.url}',
          )) {
        return;
      }
      await widget.tasks.run(
        texts.downloadUpdateEmulator,
        (task) => _emulator.download(release, context: task),
        appId: widget.game.appId,
      );
      if (mounted) {
        ui.showAppSuccess(
          context,
          texts.currentEmulatorVersion(release.version),
        );
      }
      if (mounted) await _load();
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deploy() async {
    setState(() => _busy = true);
    try {
      final target = await _patching.resolveTarget(widget.game);
      final candidates = await _emulator.deploymentTargets(target.directory);
      if (!mounted) return;
      setState(() => _busy = false);
      final selected = await _selectDeploymentFiles(candidates);
      if (selected == null || !mounted) return;
      setState(() => _busy = true);
      final plan = await _emulator.prepareDeployment(
        target,
        selectedFiles: selected,
      );
      if (!mounted) return;
      setState(() => _busy = false);
      await _installPlan(plan);
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<List<String>?> _selectDeploymentFiles(List<String> candidates) {
    final selected = candidates.toSet();
    return ui.showModalSideSheet<List<String>>(
      context: context,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, update) => ui.SideSheetScaffold(
          title: sheetContext.l10n.goldbergDeploymentTargets,
          actions: [
            ui.SideSheetHeaderButton(
              tooltip: sheetContext.l10n.patchPreview,
              onPressed: selected.isEmpty
                  ? null
                  : () => Navigator.pop(sheetContext, selected.toList()),
              icon: const ui.GlyphIcon(ui.AppGlyphs.checkCircle, size: 22),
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
              if (candidates.isEmpty)
                ui.NullStatus(
                  label: sheetContext.l10n.goldbergNoApiFiles,
                  scrollable: false,
                ),
              if (candidates.isNotEmpty)
                ui.generateSection(
                  items: [
                    for (final file in candidates)
                      ui.DecorationListItem(
                        title: Text(file),
                        onPressed: () => update(
                          () => selected.contains(file)
                              ? selected.remove(file)
                              : selected.add(file),
                        ),
                        trailing: ui.CommonCheckBox(
                          value: selected.contains(file),
                          onChanged: (value) => update(
                            () => value == true
                                ? selected.add(file)
                                : selected.remove(file),
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _installPlan(PatchInstallPlan plan) async {
    final confirmed = await showPatchInstallSheet(
      context,
      plan,
      gameName: widget.game.name,
      onSelectExecutables: (preserved) =>
          _patching.selectExecutables(plan, preserved),
    );
    if (confirmed == null || !mounted) return;
    await _run(context.l10n.installPatch, (task) async {
      final completedPlan = confirmed.plan ?? plan;
      final result = await _patching.executeInstall(
        completedPlan,
        context: task,
      );
      if (!mounted) return;
      ui.showAppSuccess(
        context,
        result.isNoOp
            ? context.l10n.patchAlreadyInstalled
            : context.l10n.patchInstallSummary(
                '${result.writtenFiles}',
                '${result.preservedFiles}',
              ),
      );
    });
  }

  Future<void> _manageFiles(ManagedPatchInstallation installation) async {
    setState(() => _busy = true);
    try {
      final target = await _patching.resolveTarget(widget.game);
      if (!mounted) return;
      await showPatchFilesSheet(
        context,
        service: _patching,
        tasks: widget.tasks,
        target: target,
        installation: installation,
      );
      await _load();
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _installationActions(ManagedPatchInstallation installation) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 8,
    children: [
      ui.TonalButton(
        key: ValueKey('patch-manage-files-${installation.id}'),
        size: ui.TonalButtonSize.compact,
        glyph: ui.AppGlyphs.resources,
        label: context.l10n.patchManageFiles,
        onPressed: _busy ? null : () => _manageFiles(installation),
      ),
      ui.TonalButton(
        size: ui.TonalButtonSize.compact,
        label: context.l10n.uninstall,
        onPressed: _busy ? null : () => _removeInstallation(installation),
      ),
    ],
  );

  Future<void> _removeInstallation(
    ManagedPatchInstallation installation,
  ) async {
    setState(() => _busy = true);
    try {
      final target = await _patching.resolveTarget(widget.game);
      final plan = await _patching.prepareUninstall(target, installation.id);
      if (!mounted) return;
      setState(() => _busy = false);
      if (await showPatchUninstallSheet(
                context,
                plan,
                gameName: widget.game.name,
              ) !=
              true ||
          !mounted) {
        return;
      }
      await _run(context.l10n.uninstallPatch, (task) async {
        final result = await _patching.executeUninstall(plan, context: task);
        if (!mounted) return;
        if (result.versionChanged || result.preservedFiles > 0) {
          ui.showAppFeedback(
            context,
            context.l10n.patchRestoreIncomplete,
            level: ui.MessageLevel.warning,
          );
        } else {
          ui.showAppSuccess(context, context.l10n.patchUninstallComplete);
        }
      });
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _chooseConfiguration() async {
    final selected = await ui.showModalSideSheet<String>(
      context: context,
      builder: (sheetContext) => ui.SideSheetScaffold(
        title: sheetContext.l10n.goldbergConfigurationLocation,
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
                for (final directory in _apiDirectories)
                  ui.DecorationListItem(
                    title: Text(p.join(directory, 'steam_settings')),
                    onPressed: () => Navigator.pop(sheetContext, directory),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
    if (selected == null || !mounted || selected == _apiDirectory) return;
    setState(() => _apiDirectory = selected);
    await _load();
  }

  Future<void> _editJson() async {
    final texts = context.l10n;
    final controller = TextEditingController(
      text: const JsonEncoder.withIndent('  ').convert({
        'achievements': _config.achievements,
        'stats': _config.stats,
        'items': _config.items,
        'default_items': _config.defaultItems,
      }),
    );
    String? error;
    final value = await ui.showFormSheet<Map<String, dynamic>>(
      context: context,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, update) => ui.FormPage(
          title: texts.editJsonDefinitions,
          error: error,
          onSave: () {
            try {
              final decoded = jsonDecode(controller.text);
              if (decoded is! Map<String, dynamic> ||
                  decoded['achievements'] is! List ||
                  decoded['stats'] is! List ||
                  decoded['items'] is! Map<String, dynamic> ||
                  decoded['default_items'] is! Map<String, dynamic>) {
                throw FormatException(texts.goldbergInvalidJsonDefinitions);
              }
              Navigator.pop(sheetContext, decoded);
            } catch (exception) {
              update(() => error = '$exception');
            }
          },
          children: [
            ui.generateSection(
              title: texts.achievementsStatsItemsJson,
              items: [
                ui.FormRow(
                  title: texts.jsonDefinitions,
                  trailing: SizedBox(
                    width: 360,
                    child: ui.FormRowTextField(
                      controller: controller,
                      maxLines: 14,
                      enabled: !_busy,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (value == null || !mounted) return;
    setState(() {
      _config.achievements = value['achievements'] as List;
      _config.stats = value['stats'] as List;
      _config.items = value['items'] as Map<String, dynamic>;
      _config.defaultItems = value['default_items'] as Map<String, dynamic>;
    });
    _updateForm?.call(() {});
  }

  Future<void> _exportConfig() async {
    final texts = context.l10n;
    final path = await FilePicker.platform.saveFile(
      dialogTitle: texts.exportConfiguration,
      fileName: 'steam_settings.zip',
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );
    if (path == null) return;
    await _run(
      texts.exportGoldbergConfiguration,
      (task) => _goldberg.exportZip(p.join(_directory, _apiDirectory), path),
    );
  }

  Future<void> _importConfig() async {
    final texts = context.l10n;
    final selected = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['zip'],
    );
    final path = selected?.files.single.path;
    if (path == null ||
        !await _confirm(
          texts.importConfiguration,
          texts.existingConfigurationWillBeBackedUpBeforeReplacementContinue,
        )) {
      return;
    }
    setState(() => _busy = true);
    try {
      final target = await _patching.resolveTarget(widget.game);
      final plan = await _goldberg.prepareImport(
        target,
        path,
        apiDirectory: _apiDirectory,
      );
      if (!mounted) return;
      setState(() => _busy = false);
      await _installPlan(plan);
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<int> _parseIds(String value) {
    final parsed = <int>[];
    for (final item
        in value.split(RegExp(r'[,\s]+')).where((item) => item.isNotEmpty)) {
      final id = int.tryParse(item);
      if (id == null || id <= 0) {
        throw FormatException(context.l10n.goldbergInvalidIds);
      }
      parsed.add(id);
    }
    return parsed;
  }

  List<String> _parseLines(String value) => value
      .split(RegExp(r'[,\n]+'))
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toList();

  Widget _field(
    String value,
    ValueChanged<String> onChanged, {
    bool obscure = false,
  }) => SizedBox(
    width: 300,
    child: obscure
        ? ui.FormRowTextField(
            initialValue: value,
            obscureText: true,
            enabled: !_busy,
            onChanged: onChanged,
          )
        : ui.FormRowTextField(
            initialValue: value,
            enabled: !_busy,
            onChanged: onChanged,
          ),
  );

  Widget _switch(String title, bool value, ValueChanged<bool> changed) =>
      ui.FormRow(
        title: title,
        onPressed: _busy
            ? null
            : () => _updateForm?.call(() => changed(!value)),
        trailing: ui.CommonSwitch(
          value: value,
          onChanged: _busy
              ? null
              : (value) => _updateForm?.call(() => changed(value)),
        ),
      );

  List<Widget> _configurationSections(BuildContext context) {
    final texts = context.l10n;
    return [
      ui.generateSection(
        title: texts.connectionAndIdentity,
        items: [
          ui.FormRow(
            title: 'AppID',
            trailing: SizedBox(
              width: 300,
              child: AppIdPickerField(
                key: const ValueKey('goldberg-app-id'),
                initialValue: _config.appId,
                enabled: !_busy,
                onChanged: (value) => _config.appId = value,
              ),
            ),
          ),
          ui.FormRow(
            title: texts.accountName,
            trailing: _field(
              _config.accountName,
              (v) => _config.accountName = v,
            ),
          ),
          ui.FormRow(
            title: texts.steamId,
            trailing: _field(_config.steamId, (v) => _config.steamId = v),
          ),
          ui.FormRow(
            title: texts.applicationTicketBase64,
            trailing: _field(
              _config.ticket,
              (v) => _config.ticket = v,
              obscure: true,
            ),
          ),
          ui.FormRow(
            title: texts.languageCode,
            trailing: _field(_config.language, (v) => _config.language = v),
          ),
          ui.FormRow(
            title: texts.listenPort,
            trailing: _field(
              '${_config.listenPort}',
              (v) => _config.listenPort = int.tryParse(v) ?? 0,
            ),
          ),
          ui.FormRow(
            title: texts.localSavePath,
            trailing: _field(
              _config.localSavePath,
              (v) => _config.localSavePath = v,
            ),
          ),
        ],
      ),
      ui.generateSection(
        title: texts.contentConfiguration,
        items: [
          ui.FormRow(
            title: texts.dlcIds,
            trailing: _field(_dlcIdsInput, (value) => _dlcIdsInput = value),
          ),
          ui.FormRow(
            title: texts.depotIds,
            trailing: _field(_depotIdsInput, (value) => _depotIdsInput = value),
          ),
          ui.FormRow(
            title: texts.supportedLanguages,
            trailing: _field(
              _config.languages.join(', '),
              (v) => _config.languages = _parseLines(v),
            ),
          ),
          ui.FormRow(
            title: texts.steamInterfaces,
            trailing: _field(
              _config.interfaces.join(', '),
              (v) => _config.interfaces = _parseLines(v),
            ),
          ),
          ui.FormRow(
            title: texts.customBroadcasts,
            trailing: _field(_config.broadcasts, (v) => _config.broadcasts = v),
          ),
        ],
      ),
      ui.generateSection(
        title: texts.behavior,
        items: [
          _switch(
            texts.disableNetworking,
            _config.disableNetworking,
            (v) => _config.disableNetworking = v,
          ),
          _switch(
            texts.offlineMode,
            _config.offline,
            (v) => _config.offline = v,
          ),
          _switch(
            texts.allDlc,
            _config.unlockAllDlc,
            (v) => _config.unlockAllDlc = v,
          ),
          _switch(
            texts.steamInput,
            _config.steamInput,
            (v) => _config.steamInput = v,
          ),
          _switch(
            texts.emulatedCloudSaves,
            _config.cloudSaves,
            (v) => _config.cloudSaves = v,
          ),
          _switch(
            texts.createCloudDirectory,
            _config.createCloudDirectory,
            (v) => _config.createCloudDirectory = v,
          ),
          _switch(
            texts.experimentalOverlay,
            _config.overlay,
            (v) => _config.overlay = v,
          ),
        ],
      ),
      ui.generateSection(
        items: [
          ui.DecorationListItem(
            leading: const ui.GlyphIcon(ui.AppGlyphs.code, size: 20),
            title: Text(texts.achievementsStatsItemsJson),
            onPressed: _editJson,
          ),
        ],
      ),
    ];
  }

  Future<void> _editConfiguration() async {
    final previous = _config;
    _config = _copyConfig(previous);
    _dlcIdsInput = _config.dlcIds.join(', ');
    _depotIdsInput = _config.depotIds.join(', ');
    var saving = false;
    final plan = await ui.showFormSheet<PatchInstallPlan>(
      context: context,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, update) {
          _updateForm = update;
          return ui.FormPage(
            title: sheetContext.l10n.goldbergSettings,
            saving: saving,
            canSave: !saving,
            onSave: () async {
              update(() => saving = true);
              try {
                _config.dlcIds = _parseIds(_dlcIdsInput);
                _config.depotIds = _parseIds(_depotIdsInput);
                final target = await _patching.resolveTarget(widget.game);
                final plan = await _goldberg.prepareSave(
                  target,
                  _config,
                  apiDirectory: _apiDirectory,
                );
                if (sheetContext.mounted) Navigator.pop(sheetContext, plan);
              } catch (error) {
                if (sheetContext.mounted) {
                  ui.showAppError(sheetContext, error);
                  update(() => saving = false);
                }
              }
            },
            children: _configurationSections(sheetContext),
          );
        },
      ),
    );
    _updateForm = null;
    _config = previous;
    if (plan != null && mounted) await _installPlan(plan);
  }

  GoldbergConfig _copyConfig(GoldbergConfig config) => GoldbergConfig(
    appId: config.appId,
    accountName: config.accountName,
    steamId: config.steamId,
    language: config.language,
    ticket: config.ticket,
    localSavePath: config.localSavePath,
    disableNetworking: config.disableNetworking,
    offline: config.offline,
    listenPort: config.listenPort,
    unlockAllDlc: config.unlockAllDlc,
    steamInput: config.steamInput,
    cloudSaves: config.cloudSaves,
    createCloudDirectory: config.createCloudDirectory,
    overlay: config.overlay,
    dlcIds: [...config.dlcIds],
    depotIds: [...config.depotIds],
    broadcasts: config.broadcasts,
    languages: [...config.languages],
    interfaces: [...config.interfaces],
    achievements: jsonDecode(jsonEncode(config.achievements)) as List,
    stats: jsonDecode(jsonEncode(config.stats)) as List,
    items: jsonDecode(jsonEncode(config.items)) as Map<String, dynamic>,
    defaultItems:
        jsonDecode(jsonEncode(config.defaultItems)) as Map<String, dynamic>,
  );

  @override
  Widget build(BuildContext context) {
    final texts = context.l10n;
    return ui.CommonScaffold(
      title: texts.goldbergSettings,
      isLoading: _busy,
      actions: [
        IconButton(
          tooltip: texts.refresh,
          onPressed: _busy ? null : _load,
          icon: const ui.GlyphIcon(ui.AppGlyphs.refresh),
        ),
      ],
      body: ListView(
        padding: ui.CommonScrollBar.pageContentPadding(
          context,
          horizontal: 16,
          top: ui.pageContentTopInset,
          bottom: 28 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          ui.generateSection(
            title: texts.goldbergEmulator,
            items: [
              ui.DecorationListItem(
                leading: const ui.GlyphIcon(
                  ui.AppGlyphs.cloudDownload,
                  size: 20,
                ),
                title: Text(texts.downloadUpdateEmulator),
                subtitle: Text(
                  _cachedVersion == null
                      ? texts.emulatorNotDownloaded
                      : texts.goldbergCachedVersion(_cachedVersion!),
                ),
                onPressed: _busy ? null : _download,
                trailing: const ui.GlyphIcon(
                  ui.AppGlyphs.chevronForward,
                  size: 18,
                ),
              ),
              ui.DecorationListItem(
                leading: const ui.GlyphIcon(ui.AppGlyphs.puzzle, size: 20),
                title: Text(texts.deployToThisGame),
                subtitle: Text(texts.goldbergDeployDescription),
                onPressed: _busy || _directory.isEmpty || _cachedVersion == null
                    ? null
                    : _deploy,
                trailing: const ui.GlyphIcon(
                  ui.AppGlyphs.chevronForward,
                  size: 18,
                ),
              ),
              if (!_installations.any((item) => item.kind == 'goldberg'))
                ui.DecorationListItem(
                  leading: const ui.GlyphIcon(ui.AppGlyphs.info, size: 20),
                  title: Text(texts.goldbergNoDeployment),
                ),
              for (final installation in _installations.where(
                (item) => item.kind == 'goldberg',
              ))
                ui.DecorationListItem(
                  leading: const ui.GlyphIcon(ui.AppGlyphs.verified, size: 20),
                  title: Text(
                    texts.goldbergDeployedVersion(installation.label ?? ''),
                  ),
                  subtitle: Text(
                    texts.patchFileCount('${installation.files.length}'),
                  ),
                  onPressed: _busy ? null : () => _manageFiles(installation),
                  trailing: _installationActions(installation),
                ),
            ],
            footer: texts.goldbergDescription,
          ),
          ui.generateSection(
            title: texts.emulatorConfiguration,
            items: [
              ui.DecorationListItem(
                leading: const ui.GlyphIcon(ui.AppGlyphs.resources, size: 20),
                title: Text(texts.goldbergConfigurationLocation),
                subtitle: Text(p.join(_apiDirectory, 'steam_settings')),
                onPressed: _busy || _apiDirectories.length < 2
                    ? null
                    : _chooseConfiguration,
              ),
              ui.DecorationListItem(
                leading: const ui.GlyphIcon(ui.AppGlyphs.sliders, size: 20),
                title: Text(texts.edit),
                subtitle: Text(texts.goldbergSelectTarget),
                onPressed: _busy ? null : _editConfiguration,
              ),
              for (final installation in _installations.where(
                (item) => item.kind == 'goldbergConfig',
              ))
                ui.DecorationListItem(
                  leading: const ui.GlyphIcon(ui.AppGlyphs.undo, size: 20),
                  title: Text(texts.goldbergRestoreConfiguration),
                  subtitle: Text(
                    installation.files.isEmpty
                        ? ''
                        : p.dirname(installation.files.first),
                  ),
                  onPressed: _busy ? null : () => _manageFiles(installation),
                  trailing: _installationActions(installation),
                ),
            ],
          ),
          ui.generateSection(
            title: texts.configurationActions,
            items: [
              ui.DecorationListItem(
                leading: const ui.GlyphIcon(ui.AppGlyphs.export, size: 20),
                title: Text(texts.exportZip),
                onPressed: _busy || _directory.isEmpty ? null : _exportConfig,
              ),
              ui.DecorationListItem(
                leading: const ui.GlyphIcon(ui.AppGlyphs.importFile, size: 20),
                title: Text(texts.importConfigurationZip),
                onPressed: _busy || _directory.isEmpty ? null : _importConfig,
              ),
              ui.DecorationListItem(
                leading: const ui.GlyphIcon(ui.AppGlyphs.refresh, size: 20),
                title: Text(texts.reload2),
                onPressed: _busy ? null : _load,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
