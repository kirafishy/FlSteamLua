import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../core/steam_process_actions.dart';
import '../../core/release_repository.dart';
import '../../core/task_center.dart';
import '../../platform/desktop/folder_launcher.dart';
import '../../ui/context.dart';
import '../../ui/localization.dart';
import '../../ui/ui.dart' as ui;
import 'cloud_workflows.dart';
import 'cloud_service.dart';

class CloudRedirectPluginPage extends StatefulWidget {
  const CloudRedirectPluginPage({
    super.key,
    required this.service,
    this.tasks,
    this.steamProcess,
  });

  final CloudService service;
  final TaskCenter? tasks;
  final SteamProcessActions? steamProcess;

  @override
  State<CloudRedirectPluginPage> createState() =>
      _CloudRedirectPluginPageState();
}

class _CloudRedirectPluginPageState extends State<CloudRedirectPluginPage> {
  CloudPluginStatus? _status;
  CloudPluginRelease? _release;
  CloudPluginInstallation? _installation;
  CloudPluginSettings? _settings;
  String? _latestVersion;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _load({
    bool checkRelease = true,
    bool forceRelease = false,
  }) async {
    try {
      await widget.service.refresh(includeRemote: false);
      final status = await widget.service.inspectPlugin();
      final installation = await widget.service.installedPluginMetadata();
      final settings = await widget.service.cloudPluginSettings();
      if (mounted) {
        setState(() {
          _status = status;
          _installation = installation;
          _settings = settings;
        });
      }
      if (checkRelease) unawaited(_loadLatestVersion(force: forceRelease));
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  Future<void> _loadLatestVersion({bool force = false}) async {
    final repository = widget.service.pluginRepository;
    try {
      final release = await (force
          ? widget.service.refreshPluginRelease()
          : widget.service.cachedPluginRelease());
      if (mounted && widget.service.pluginRepository == repository) {
        setState(() {
          _release = release;
          _latestVersion = release.tag;
        });
      }
    } catch (_) {
      if (mounted && widget.service.pluginRepository == repository) {
        setState(() {
          _release = null;
          _latestVersion = null;
        });
      }
    }
  }

  Future<void> _editRepository() async {
    final selected = await ui.showFormSheet<String>(
      context: context,
      builder: (_) => _CloudPluginRepositoryForm(
        initialValue: widget.service.pluginRepository,
      ),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
      _release = null;
      _latestVersion = null;
    });
    try {
      final release = await widget.service.setPluginRepository(selected);
      if (mounted) {
        setState(() {
          _release = release;
          _latestVersion = release.tag;
        });
      }
      await _load(checkRelease: false);
    } catch (error) {
      if (mounted) {
        setState(() {
          _release = null;
          _latestVersion = null;
          _error = ui.appErrorText(context, error);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run(
    String title,
    Future<void> Function(TaskContext? task) action, {
    bool announce = true,
    bool requiresStoppedSteam = false,
    String? explanation,
    bool backup = false,
  }) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (requiresStoppedSteam &&
          !await confirmCloudOperation(
            context,
            title: title,
            details: [(context.l10n.path, _status?.path ?? '')],
            steam: widget.steamProcess,
            stopSteam: true,
            backup: backup,
            explanation: explanation,
          )) {
        return;
      }
      if (!mounted) return;
      final tasks = widget.tasks;
      if (tasks == null) {
        await widget.service.runMutation(() => action(null));
      } else {
        await tasks.run(
          title,
          (task) => widget.service.runMutation(() => action(task)),
        );
      }
      if (mounted && announce) {
        ui.showAppSuccess(context, context.l10n.cloudConfigurationSavedRestart);
      }
      await _load(checkRelease: false);
    } on TaskCancelled {
      if (mounted) ui.showAppFeedback(context, context.l10n.operationCancelled);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _installOrUpdate() async {
    CloudPluginRelease? release = _release;
    try {
      release ??= await widget.service.refreshPluginRelease();
    } catch (error) {
      if (mounted) setState(() => _error = ui.appErrorText(context, error));
      return;
    }
    if (!mounted) return;
    final replacing = _status?.installed == true;
    if (replacing &&
        await ui.AppDialogs.confirm(
              context,
              title: context.l10n.cloudPluginReplace,
              message:
                  '${context.l10n.cloudPluginSource}: ${release.repository.value}\n'
                  '${context.l10n.versionLabel}: ${release.tag}',
              confirmText: context.l10n.continueLabel,
            ) !=
            true) {
      return;
    }
    if (!mounted) return;
    await _run(
      context.l10n.installOrUpdatePlugin,
      (task) => widget.service.installPlugin(context: task, release: release),
      requiresStoppedSteam: true,
      backup: replacing,
    );
  }

  Future<void> _toggle(bool enabled) async {
    if (enabled && !(_status?.installed ?? false)) {
      await _run(context.l10n.enableSaveRedirection, (task) async {
        await widget.service.installPlugin(context: task);
        await widget.service.enableRedirect();
      }, requiresStoppedSteam: true);
      return;
    }
    if (enabled) {
      await _run(
        context.l10n.enableKernel,
        (_) => widget.service.enableRedirect(),
        requiresStoppedSteam: true,
      );
    } else {
      await _run(
        context.l10n.disableKernel,
        (_) => widget.service.disableRedirect(),
        requiresStoppedSteam: true,
      );
    }
  }

  Future<void> _remove() => _run(
    context.l10n.removeCloudRedirectPlugin,
    (task) => widget.service.removePlugin(context: task),
    requiresStoppedSteam: true,
    explanation: context.l10n.removeCloudRedirectPluginDescription,
    backup: true,
  );

  Future<void> _resetLocalCache() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final plan = await widget.service.previewLocalCacheReset();
      if (!mounted) return;
      final confirmed = await confirmCloudOperation(
        context,
        title: context.l10n.cloudCacheReset,
        explanation: context.l10n.cloudCacheResetConfirm,
        details: [
          for (final directory in plan.directories)
            (context.l10n.cloudPluginCache, directory),
        ],
        steam: widget.steamProcess,
        stopSteam: true,
      );
      if (!confirmed || !mounted) return;
      final reset = await runCloudOperation(
        context,
        widget.service,
        title: context.l10n.cloudCacheReset,
        tasks: widget.tasks,
        action: (task) => widget.service.resetLocalCache(plan, context: task),
        success: context.l10n.cloudCacheResetComplete,
      );
      if (reset && mounted) await _load(checkRelease: false);
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _details() {
    final status = _status!;
    ui.showModalSideSheet(
      context: context,
      builder: (_) => ui.SideSheetScaffold(
        title: context.l10n.details,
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
                  title: Text(context.l10n.path),
                  subtitle: SelectableText(status.path),
                ),
                ui.DecorationListItem(
                  title: Text(context.l10n.fileSizeLabel),
                  subtitle: Text(_size(status.size)),
                ),
                if (_installation != null) ...[
                  ui.DecorationListItem(
                    title: Text(context.l10n.cloudPluginSource),
                    subtitle: SelectableText(_installation!.repository),
                  ),
                  ui.DecorationListItem(
                    title: Text(context.l10n.cloudPluginHash),
                    subtitle: SelectableText(_installation!.sha256Digest),
                  ),
                ],
                if (status.modifiedAt != null)
                  ui.DecorationListItem(
                    title: Text(context.l10n.updatedLabel),
                    subtitle: Text('${status.modifiedAt!.toLocal()}'),
                  ),
                ui.DecorationListItem(
                  title: Text(context.l10n.openFolder),
                  onPressed: _openFolder,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openFolder() async {
    final path = _status?.path;
    if (path == null || path.isEmpty) return;
    final directory = Directory(p.dirname(path));
    await directory.create(recursive: true);
    await openFolder(directory.path);
  }

  String _size(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB'];
    var value = bytes.toDouble();
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(value >= 10 || unit == 0 ? 0 : 1)} '
        '${units[unit]}';
  }

  ui.TonalChip _stateChip(BuildContext context, CloudPluginStatus status) {
    final scheme = context.colorScheme;
    final (label, background, foreground) = !status.installed
        ? (
            context.l10n.notInstalled,
            scheme.surfaceContainerHighest,
            scheme.onSurfaceVariant,
          )
        : status.enabled
        ? (
            context.l10n.configurationEnabled,
            scheme.primaryContainer,
            scheme.onPrimaryContainer,
          )
        : (
            context.l10n.disabled,
            scheme.tertiaryContainer,
            scheme.onTertiaryContainer,
          );
    return ui.TonalChip(
      label: label,
      color: background,
      foregroundColor: foreground,
    );
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final settings = _settings;
    final updateAvailable =
        status?.installed == true &&
        _latestVersion != null &&
        (status?.managedVersion != _latestVersion ||
            _installation?.repository != widget.service.pluginRepository);
    return ui.CommonScaffold(
      title: context.l10n.cloudRedirectPlugin,
      isLoading: _busy,
      actions: [
        IconButton(
          tooltip: context.l10n.refresh,
          onPressed: _busy ? null : () => _load(forceRelease: true),
          icon: const ui.GlyphIcon(ui.AppGlyphs.refresh),
        ),
      ],
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          ui.pageContentTopInset,
          16,
          20 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: ui.LogRecordCard(
                time: DateTime.now().toLocal().toString().split('.').first,
                level: context.l10n.failed,
                message: _error!,
                tone: ui.RecordTone.error,
              ),
            ),
          ui.generateSection(
            title: context.l10n.pluginManagement,
            items: [
              ui.DecorationListItem(
                leading: const ui.GlyphIcon(ui.AppGlyphs.layers),
                title: Text(context.l10n.cloudRedirectPlugin),
                subtitle: Text(
                  status?.managedVersion ??
                      status?.version ??
                      context.l10n.cloudNotRuntimeVerified,
                ),
                onPressed: status?.installed == true ? _details : null,
                trailing: status == null
                    ? const ui.CommonCircleLoading(size: 18)
                    : _stateChip(context, status),
              ),
              ui.DecorationListItem(
                key: const ValueKey('cloud-plugin-repository'),
                leading: const ui.GlyphIcon(ui.AppGlyphs.link),
                title: Text(context.l10n.cloudPluginRepository),
                subtitle: Text(widget.service.pluginRepository),
                onPressed: _busy ? null : _editRepository,
                trailing: const ui.GlyphIcon(
                  ui.AppGlyphs.chevronForward,
                  size: 18,
                ),
              ),
              if (status != null)
                ui.DecorationListItem(
                  leading: const ui.GlyphIcon(ui.AppGlyphs.settings),
                  title: Text(context.l10n.localSaveRedirection),
                  subtitle: Text(
                    status.installed
                        ? context.l10n.cloudConfigurationRestartDescription
                        : context.l10n.installOrUpdatePlugin,
                  ),
                  onPressed: _busy || !status.installed
                      ? null
                      : () => _toggle(!status.enabled),
                  trailing: ui.CommonSwitch(
                    value: status.enabled,
                    onChanged: _busy || !status.installed ? null : _toggle,
                  ),
                ),
              if (updateAvailable)
                ui.DecorationListItem(
                  key: const ValueKey('cloud-redirect-update'),
                  leading: const ui.GlyphIcon(
                    ui.AppGlyphs.cloudDownload,
                    size: 20,
                  ),
                  title: Text(context.l10n.cloudRedirectUpdateAvailable),
                  subtitle: Text(
                    context.l10n.cloudRedirectVersion(_latestVersion!),
                  ),
                  onPressed: _busy ? null : _installOrUpdate,
                  trailing: const ui.GlyphIcon(
                    ui.AppGlyphs.chevronForward,
                    size: 18,
                  ),
                ),
            ],
          ),
          ui.generateSection(
            title: context.l10n.kernelIntegration,
            items: [
              ui.DecorationListItem(
                leading: const ui.GlyphIcon(ui.AppGlyphs.wrench),
                title: Text(context.l10n.openSteamtoolCore),
                subtitle: Text(
                  widget.service.status.coreReady
                      ? context.l10n.cloudCoreReady
                      : context.l10n.cloudCoreMissing,
                ),
              ),
            ],
          ),
          ui.generateSection(
            title: context.l10n.cloudParentalSettings,
            footer: context.l10n.cloudConfigurationRestartDescription,
            items: [
              ui.FormRowSwitch(
                key: const ValueKey('cloud-parental-ignore'),
                title: context.l10n.cloudParentalIgnore,
                value: settings?.parentalIgnorePlaytime ?? false,
                onChanged: _busy || settings == null
                    ? null
                    : (value) => _run(
                        context.l10n.save,
                        (_) => widget.service.saveCloudPluginSettings(
                          CloudPluginSettings(
                            parentalIgnorePlaytime: value,
                            parentalBypassPlaytime:
                                settings.parentalBypassPlaytime,
                          ),
                        ),
                      ),
              ),
              ui.FormRowSwitch(
                key: const ValueKey('cloud-parental-bypass'),
                title: context.l10n.cloudParentalBypass,
                value: settings?.parentalBypassPlaytime ?? false,
                onChanged: _busy || settings == null
                    ? null
                    : (value) => _run(
                        context.l10n.save,
                        (_) => widget.service.saveCloudPluginSettings(
                          CloudPluginSettings(
                            parentalIgnorePlaytime:
                                settings.parentalIgnorePlaytime,
                            parentalBypassPlaytime: value,
                          ),
                        ),
                      ),
              ),
            ],
          ),
          if (widget.service.provider != 'steam760' ||
              widget.service.supportsSteam760)
            ui.generateSection(
              title: context.l10n.cloudMetadataSync,
              footer: context.l10n.cloudConfigurationRestartDescription,
              items: [
                ui.FormRowSwitch(
                  title: context.l10n.cloudSyncAchievements,
                  value: widget.service.status.syncAchievements,
                  onChanged: _busy
                      ? null
                      : (value) => _run(
                          context.l10n.save,
                          (_) => widget.service.setMetadataSync(
                            achievements: value,
                            playtime: widget.service.status.syncPlaytime,
                          ),
                        ),
                ),
                ui.FormRowSwitch(
                  title: context.l10n.cloudSyncPlaytime,
                  value: widget.service.status.syncPlaytime,
                  onChanged: _busy
                      ? null
                      : (value) => _run(
                          context.l10n.save,
                          (_) => widget.service.setMetadataSync(
                            achievements:
                                widget.service.status.syncAchievements,
                            playtime: value,
                          ),
                        ),
                ),
              ],
            ),
          ui.generateSection(
            title: context.l10n.actions,
            items: [
              ui.DecorationListItem(
                key: const ValueKey('cloud-plugin-reset-cache'),
                leading: const ui.GlyphIcon(ui.AppGlyphs.reset),
                title: Text(
                  context.l10n.cloudCacheReset,
                  style: TextStyle(color: context.colorScheme.error),
                ),
                subtitle: Text(context.l10n.cloudCacheResetDescription),
                onPressed: _busy || widget.service.busy
                    ? null
                    : _resetLocalCache,
                trailing: ui.TonalButton(
                  label: context.l10n.reset,
                  onPressed: _busy || widget.service.busy
                      ? null
                      : _resetLocalCache,
                ),
              ),
              ui.DecorationListItem(
                leading: const ui.GlyphIcon(ui.AppGlyphs.cloudDownload),
                title: Text(context.l10n.installOrUpdatePlugin),
                onPressed: _busy ? null : _installOrUpdate,
                trailing: const ui.GlyphIcon(
                  ui.AppGlyphs.chevronForward,
                  size: 18,
                ),
              ),
              ui.DecorationListItem(
                leading: const ui.GlyphIcon(ui.AppGlyphs.delete),
                title: Text(
                  context.l10n.removeCloudRedirectPlugin,
                  style: TextStyle(color: context.colorScheme.error),
                ),
                subtitle: Text(
                  context.l10n.removeCloudRedirectPluginDescription,
                ),
                onPressed: _busy || !(status?.installed ?? false)
                    ? null
                    : _remove,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// Adapts KernelSettingsPage's repository form to the cloud plugin source.
class _CloudPluginRepositoryForm extends StatefulWidget {
  const _CloudPluginRepositoryForm({required this.initialValue});

  final String initialValue;

  @override
  State<_CloudPluginRepositoryForm> createState() =>
      _CloudPluginRepositoryFormState();
}

class _CloudPluginRepositoryFormState
    extends State<_CloudPluginRepositoryForm> {
  late final _controller = TextEditingController(text: widget.initialValue);
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final repository = ReleaseRepository.tryParse(_controller.text);
    if (repository == null) {
      setState(() => _error = context.l10n.cloudPluginRepositoryHint);
      return;
    }
    Navigator.of(context).pop(repository.value);
  }

  void _fill(String value) {
    final text = ReleaseRepository.parse(value).webUrl.toString();
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    setState(() => _error = null);
  }

  @override
  Widget build(BuildContext context) => ui.FormPage(
    title: context.l10n.cloudPluginRepository,
    onSave: _save,
    error: _error,
    children: [
      ui.generateSection(
        footer: context.l10n.cloudPluginRepositoryHint,
        items: [
          ui.FormRow(
            title: context.l10n.cloudPluginRepository,
            trailing: ui.FormRowTextField(
              key: const ValueKey('cloud-plugin-repository-input'),
              controller: _controller,
              autofocus: true,
              hintText: context.l10n.cloudPluginRepositoryHint,
              onChanged: (_) => setState(() => _error = null),
            ),
          ),
        ],
      ),
      ui.generateSection(
        title: context.l10n.repositoryShortcuts,
        items: [
          for (final entry in [
            (cloudPluginDefaultRepository, context.l10n.cloudPluginUpstream),
            (cloudPluginCommunityRepository, context.l10n.cloudPluginCommunity),
          ])
            ui.DecorationListItem(
              key: ValueKey('cloud-plugin-source-${entry.$1}'),
              leading: const ui.GlyphIcon(ui.AppGlyphs.link),
              title: Text(entry.$1),
              subtitle: Text(entry.$2),
              onPressed: () => _fill(entry.$1),
              trailing: ui.TonalButton(
                size: ui.TonalButtonSize.compact,
                label: context.l10n.fillRepository,
                onPressed: () => _fill(entry.$1),
              ),
            ),
        ],
      ),
    ],
  );
}
