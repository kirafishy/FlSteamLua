import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../core/app_changelog.dart';
import '../core/app_release.dart';
import '../core/release_repository.dart';
import '../core/settings_store.dart';
import '../features/cloud/cloud_redirect_plugin_page.dart';
import '../features/kernel/kernel_install_paths.dart';
import '../features/kernel/kernel_models.dart';
import '../features/kernel/kernel_settings_page.dart';
import '../features/library/lua_directories_page.dart';
import '../features/library/library_service.dart';
import '../features/network/network_settings_page.dart';
import '../features/preferences/preferences_controller.dart';
import '../features/preferences/preferences_page.dart';
import '../features/preferences/settings_controller.dart';
import '../features/steam/steam_close_action.dart';
import '../features/store/steam_store_integration_page.dart';
import '../platform/desktop/update_service.dart';
import '../ui/localization.dart';
import '../ui/ui.dart' as ui;
import '../ui/context.dart';
import 'app_services.dart';
import 'data_management_page.dart';
import 'kernel_installation_page.dart';
import 'quick_start_page.dart';
import 'support_sheet.dart';
import 'theme_settings_page.dart';
import 'widgets.dart';

String _themeValue(BuildContext context, String theme) => switch (theme) {
  'light' => context.l10n.light,
  'dark' => context.l10n.dark,
  _ => context.l10n.followSystem,
};

final _activeUpdateFlows = <BuildContext>{};

Future<void> showApplicationUpdateFlow({
  required BuildContext context,
  required AppServices services,
  required ApplicationRelease release,
}) async {
  final root = Navigator.of(context, rootNavigator: true).overlay!.context;
  if (!_activeUpdateFlows.add(root)) return;
  try {
    final download = await ui.showModalSideSheet<bool>(
      context: root,
      builder: (_) => ReleaseSheet(release: release),
    );
    if (download != true || !root.mounted) return;
    final file = await services.preferences.downloadApplicationUpdate(release);
    if (!root.mounted) return;
    final installer =
        Platform.isWindows && p.extension(file.path).toLowerCase() == '.exe';
    if (installer) {
      final install = await ui.AppDialogs.confirm(
        root,
        title: root.l10n.updateReadyTitle,
        message: root.l10n.updateReadyDescription,
        cancelText: root.l10n.later,
        confirmText: root.l10n.installUpdateNow,
      );
      if (!root.mounted) return;
      if (install == true) {
        await Process.start(
          file.path,
          const [],
          mode: ProcessStartMode.detached,
        );
        return;
      }
    }
    ui.showAppFeedback(
      root,
      root.l10n.updateDownloaded(file.path),
      level: ui.MessageLevel.success,
      actionState: ui.MessageActionState(
        actionText: root.l10n.openFolder2,
        action: () => Process.start('explorer.exe', [
          file.parent.path,
        ], mode: ProcessStartMode.detached),
      ),
    );
  } catch (error) {
    if (root.mounted) ui.showAppError(root, error);
  } finally {
    _activeUpdateFlows.remove(root);
  }
}

class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.services,
    required this.onOpenPage,
  });

  final AppServices services;
  final void Function(Widget) onOpenPage;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([services.kernel, services.cloud]),
    builder: (context, _) => _buildSettings(context),
  );

  Widget _buildSettings(BuildContext context) {
    final settings = services.settings;
    final values = SettingsController.forStore(settings);
    final locale = resolveAppLocale(values.setting('language', 'zh').value);
    final kernel = services.kernel.installed;
    return ui.CommonScaffold(
      title: context.l10n.settings,
      body: ListView(
        padding: ui.CommonScrollBar.pageContentPadding(
          context,
          horizontal: 16,
          top: ui.pageContentTopInset,
          bottom: 20 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          ui.generateSection(
            title: context.l10n.generalGroup,
            items: [
              _SettingsRow(
                key: const ValueKey('quick-start-settings'),
                glyph: ui.AppGlyphs.layers,
                title: context.l10n.quickStart,
                onPressed: () => onOpenPage(QuickStartPage(services: services)),
              ),
              ui.ListItem<Locale>.options(
                key: const ValueKey('language-selector'),
                leading: const ui.GlyphIcon(ui.AppGlyphs.language, size: 20),
                title: Text(context.l10n.displayLanguage),
                options: AppLocalizations.supportedLocales,
                value: locale,
                textBuilder: (option) =>
                    lookupAppLocalizations(option).languageName,
                onChanged: (option) => showAction(context, () async {
                  await values
                      .setting('language', 'zh')
                      .set(option.toLanguageTag());
                }),
              ),
              _SettingsRow(
                key: const ValueKey('theme-settings'),
                glyph: ui.AppGlyphs.paintbrush,
                title: context.l10n.theme,
                subtitle: Text(_themeValue(context, values.theme.value)),
                onPressed: () =>
                    onOpenPage(ThemeSettingsPage(settings: settings)),
              ),
              _SettingsRow(
                key: const ValueKey('general-settings'),
                glyph: ui.AppGlyphs.settings,
                title: context.l10n.general,
                onPressed: () =>
                    onOpenPage(_GeneralSettingsPage(settings: settings)),
              ),
              _SettingsRow(
                key: const ValueKey('steam-file-settings'),
                glyph: ui.AppGlyphs.resources,
                title: context.l10n.steamClientSettings,
                onPressed: () => onOpenPage(SteamFilesPage(services: services)),
              ),
              _SettingsRow(
                key: const ValueKey('lua-directories-settings'),
                glyph: ui.AppGlyphs.code,
                title: context.l10n.luaDirectories,
                onPressed: settings.steamPath.isEmpty
                    ? null
                    : () => onOpenPage(
                        LuaDirectoriesPage(
                          steamPath: settings.steamPath,
                          configRoot: kernelInstallRootOf(settings),
                          onSaved: () async {
                            await services.library.scan();
                            await services.lanTransfer.refreshDirectories();
                          },
                        ),
                      ),
              ),
              _SettingsRow(
                key: const ValueKey('steam-store-integration-settings'),
                glyph: ui.AppGlyphs.link,
                title: context.l10n.steamStoreIntegration,
                onPressed: () => onOpenPage(
                  SteamStoreIntegrationPage(
                    extensions: services.storeExtensions,
                  ),
                ),
              ),
              _SettingsRow(
                key: const ValueKey('data-management-settings'),
                glyph: ui.AppGlyphs.broom,
                title: context.l10n.dataManagement,
                onPressed: () =>
                    onOpenPage(DataManagementPage(services: services)),
              ),
            ],
          ),
          ui.generateSection(
            title: context.l10n.coreAndPlugins,
            items: [
              _SettingsRow(
                key: const ValueKey('kernel-installation-settings'),
                glyph: ui.AppGlyphs.layers,
                title: context.l10n.installationMode,
                subtitle: Text(
                  services.kernel.installMode ==
                          KernelInstallMode.dedicatedDirectory
                      ? context.l10n.flSteamLuaDirectoryInstallation
                      : context.l10n.steamDirectoryInstallation,
                ),
                onPressed: () =>
                    onOpenPage(KernelInstallationPage(services: services)),
              ),
              _SettingsRow(
                glyph: ui.AppGlyphs.memory,
                title: context.l10n.openSteamtoolCore,
                subtitle: Text(
                  kernel.installed
                      ? kernel.version ?? context.l10n.unknownVersion
                      : context.l10n.notInstalled,
                ),
                onPressed: () => onOpenPage(
                  KernelSettingsPage(
                    service: services.kernel,
                    tasks: services.tasks,
                    settings: services.settings,
                    steamProcess: services.library.processActions,
                  ),
                ),
              ),
              _SettingsRow(
                glyph: ui.AppGlyphs.cloudSync,
                title: context.l10n.cloudRedirectPlugin,
                subtitle: Text(
                  services.cloud.status.enabled
                      ? services.cloud.provider
                      : context.l10n.disabled,
                ),
                onPressed: () => onOpenPage(
                  CloudRedirectPluginPage(
                    service: services.cloud,
                    tasks: services.tasks,
                    steamProcess: services.library.processActions,
                  ),
                ),
              ),
            ],
          ),
          ui.generateSection(
            title: context.l10n.downloadsAndNetwork,
            items: [
              _SettingsRow(
                glyph: ui.AppGlyphs.vpn,
                title: context.l10n.networkAndDownloadSources,
                onPressed: () => onOpenPage(
                  NetworkSettingsPage(
                    settings: settings,
                    tasks: services.tasks,
                  ),
                ),
              ),
              _SettingsRow(
                glyph: ui.AppGlyphs.sliders,
                title: context.l10n.backgroundAndStartupPreferences,
                onPressed: () => onOpenPage(
                  PreferencesPage(
                    controller: services.preferences,
                    settings: settings,
                  ),
                ),
              ),
            ],
          ),
          ui.generateSection(
            title: context.l10n.other,
            items: [
              _SettingsRow(
                key: const ValueKey('about-settings'),
                glyph: ui.AppGlyphs.info,
                title: context.l10n.aboutFlsteamlua,
                subtitle: Text('v$appVersion'),
                onPressed: () => onOpenPage(AboutPage(services: services)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    super.key,
    required this.glyph,
    required this.title,
    this.subtitle,
    required this.onPressed,
  });

  final ui.Glyph glyph;
  final String title;
  final Widget? subtitle;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => ui.ListItem<void>(
    leading: ui.GlyphIcon(glyph, size: 20),
    title: Text(title),
    subtitle: subtitle,
    onTap: onPressed,
    trailing: ui.GlyphIcon(
      ui.AppGlyphs.chevronForward,
      size: 18,
      color: context.colorScheme.onSurfaceVariant,
    ),
  );
}

class _GeneralSettingsPage extends StatelessWidget {
  const _GeneralSettingsPage({required this.settings});

  final SettingsStore settings;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: SettingsController.forStore(settings),
    builder: (context, _) => ui.CommonScaffold(
      title: context.l10n.general,
      body: ListView(
        padding: ui.CommonScrollBar.pageContentPadding(
          context,
          horizontal: 16,
          top: ui.pageContentTopInset,
          bottom: 20 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          ui.generateSection(
            title: context.l10n.appearanceAndInteraction,
            items: [
              ui.ListItem<bool>.toggle(
                key: const ValueKey('sidebar-switch'),
                title: Text(context.l10n.expandedSidebar),
                value: SettingsController.forStore(settings)
                    .setting('sidebarExpanded', false)
                    .value,
                onChanged: (value) => showAction(context, () async {
                  await SettingsController.forStore(settings)
                      .setting('sidebarExpanded', false)
                      .set(value);
                }),
              ),
              ui.ListItem<bool>.toggle(
                key: const ValueKey('tray-switch'),
                title: Text(context.l10n.keepRunningInTheTray),
                value: SettingsController.forStore(settings)
                    .setting('minimizeToTray', true)
                    .value,
                onChanged: (value) => showAction(context, () async {
                  await SettingsController.forStore(settings)
                      .setting('minimizeToTray', true)
                      .set(value);
                }),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class SteamFilesPage extends StatefulWidget {
  const SteamFilesPage({super.key, required this.services});

  final AppServices services;

  @override
  State<SteamFilesPage> createState() => _SteamFilesPageState();
}

class _SteamFilesPageState extends State<SteamFilesPage> {
  late final TextEditingController _steamPath;
  String? _pathError;
  bool _saving = false;

  SettingsStore get settings => widget.services.settings;
  PreferencesController get preferences => widget.services.preferences;
  SteamUpdateControlController get _updates =>
      widget.services.library.steamUpdateControl;

  @override
  void initState() {
    super.initState();
    _steamPath = TextEditingController(text: settings.steamPath);
    preferences.addListener(_preferencesChanged);
    widget.services.library.steamUpdateChanges.addListener(_preferencesChanged);
    unawaited(_loadUpdateControl());
  }

  @override
  void dispose() {
    preferences.removeListener(_preferencesChanged);
    widget.services.library.steamUpdateChanges.removeListener(
      _preferencesChanged,
    );
    _steamPath.dispose();
    super.dispose();
  }

  void _preferencesChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _pickDirectory(TextEditingController controller) async {
    final localeText = context.l10n;
    final selected = await FilePicker.platform.getDirectoryPath(
      dialogTitle: localeText.chooseAFolder,
      initialDirectory:
          controller.text.isNotEmpty &&
              await Directory(controller.text).exists()
          ? controller.text
          : null,
    );
    if (selected != null && mounted) setState(() => controller.text = selected);
  }

  Future<void> _editPath(
    TextEditingController controller,
    String title,
    String hint,
  ) async {
    final value = await ui.showFlDialog<String>(
      context: context,
      builder: (context) =>
          ui.InputDialog(title: title, value: controller.text, hintText: hint),
    );
    if (value != null && mounted) {
      setState(() => controller.text = value.trim());
    }
  }

  Future<void> _savePaths() async {
    final localeText = context.l10n;
    setState(() {
      _saving = true;
      _pathError = null;
    });
    try {
      final steam = _steamPath.text.trim();
      if (steam.isEmpty || !await File(p.join(steam, 'steam.exe')).exists()) {
        throw FormatException(
          localeText.chooseTheSteamInstallationFolderContainingSteamExe,
        );
      }
      await settings.set('steamPath', p.normalize(p.absolute(steam)));
      await widget.services.tasks.run(
        localeText.refreshGameLibrary,
        (task) => widget.services.library.scan(context: task),
      );
      await widget.services.kernel.syncManifestConfiguration();
      await widget.services.lanTransfer.refreshDirectories();
      await widget.services.preferences.refreshPlatformState();
      await _loadUpdateControl();
      if (mounted) {
        ui.showAppSuccess(
          context,
          localeText.pathsSavedAndGameLibraryRefreshed,
        );
      }
    } catch (error) {
      if (mounted) setState(() => _pathError = '$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _loadUpdateControl() async {
    try {
      await widget.services.library.readSteamUpdateControl();
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    }
  }

  Future<void> _setUpdateControl({
    bool? disableUpdateCheck,
    bool? disableForcedUpdate,
  }) async {
    final updates = _updates;
    if (updates.confirmed == null) return;
    try {
      if (!await confirmAndStopSteam(
        context,
        widget.services.library.processActions,
      )) {
        return;
      }
      if (!mounted) return;
      if (disableUpdateCheck != null) {
        await updates.disableUpdateCheck.set(disableUpdateCheck);
      } else {
        await updates.disableForcedUpdate.set(disableForcedUpdate!);
      }
      if (!mounted) return;
      ui.showAppSuccess(context, context.l10n.operationCompleted);
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    }
  }

  Future<void> _refreshPreferences() async {
    try {
      await preferences.refreshPlatformState();
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    }
  }

  Future<void> _setOfflineMode(bool value) async {
    try {
      await preferences.setOfflineMode(value);
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    }
  }

  @override
  Widget build(BuildContext context) => ui.CommonScaffold(
    title: context.l10n.steamClientSettings,
    isLoading: _saving || preferences.isRefreshingPlatform,
    actions: [
      ui.DashboardIconButton(
        key: const ValueKey('refresh-steam-state'),
        glyph: ui.AppGlyphs.refresh,
        tooltip: context.l10n.refreshSteamState,
        onPressed: preferences.isRefreshingPlatform
            ? null
            : _refreshPreferences,
      ),
    ],
    body: ListView(
      padding: ui.CommonScrollBar.pageContentPadding(
        context,
        horizontal: 16,
        top: ui.pageContentTopInset,
        bottom: 20 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        ui.generateSection(
          title: context.l10n.steamInstallationFolder,
          items: [
            ui.ListItem<void>(
              key: const ValueKey('steam-path-row'),
              leading: const ui.GlyphIcon(ui.AppGlyphs.resources),
              title: Text(context.l10n.steamInstallationFolder),
              subtitle: Text(
                _steamPath.text.isEmpty
                    ? context.l10n.notConfigured
                    : _steamPath.text,
              ),
              onTap: () =>
                  showAction(context, () => _pickDirectory(_steamPath)),
              trailing: IconButton(
                key: const ValueKey('steam-path-field'),
                tooltip: context.l10n.edit,
                onPressed: () => _editPath(
                  _steamPath,
                  context.l10n.steamInstallationFolder,
                  context.l10n.theFolderContainingSteamExe,
                ),
                icon: const ui.GlyphIcon(ui.AppGlyphs.edit, size: 18),
              ),
            ),
            ui.ListItem<void>(
              key: const ValueKey('save-paths'),
              leading: const ui.GlyphIcon(ui.AppGlyphs.checkCircle),
              title: Text(context.l10n.saveAndRefreshLibrary),
              onTap: _saving ? null : _savePaths,
              trailing: _saving
                  ? const SizedBox.square(
                      dimension: 18,
                      child: ui.CommonCircleLoading(size: 18),
                    )
                  : const ui.GlyphIcon(ui.AppGlyphs.chevronForward, size: 18),
            ),
          ],
          footer:
              context.l10n.chooseTheSteamInstallationFolderContainingSteamExe,
        ),
        if (_pathError != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: ui.CommonCard(
              isError: true,
              inert: true,
              padding: const EdgeInsets.all(16),
              child: SelectableText(_pathError!),
            ),
          ),
        ui.generateSection(
          title: context.l10n.steamState,
          items: [
            ui.DecorationListItem(
              key: const ValueKey('open-steam-console'),
              leading: const ui.GlyphIcon(ui.AppGlyphs.code),
              title: Text(context.l10n.openSteamConsole),
              onPressed: () =>
                  showAction(context, widget.services.library.openSteamConsole),
              trailing: const ui.GlyphIcon(
                ui.AppGlyphs.chevronForward,
                size: 18,
              ),
            ),
            ui.ListItem<bool>.toggle(
              key: const ValueKey('steam-offline-switch'),
              leading: const ui.GlyphIcon(ui.AppGlyphs.vpn),
              title: Text(context.l10n.steamOfflineMode),
              value: preferences.offlineSetting.value ?? false,
              onChanged: preferences.offlineEnabled == null
                  ? null
                  : _setOfflineMode,
            ),
            if (preferences.offlineEnabled == null)
              ui.ListItem<void>(
                leading: const ui.GlyphIcon(ui.AppGlyphs.info),
                title: Text(
                  context
                      .l10n
                      .noRecentSteamAccountWasReadSignInToSteamThenRefreshTheState,
                ),
              ),
          ],
        ),
        if (preferences.platformError != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: ui.CommonCard(
              isError: true,
              inert: true,
              padding: const EdgeInsets.all(16),
              child: SelectableText('${preferences.platformError}'),
            ),
          ),
        ui.generateSection(
          title: context.l10n.steamUpdateControl,
          items: [
            ui.ListItem<bool>.toggle(
              key: const ValueKey('disable-steam-update-check'),
              leading: const ui.GlyphIcon(ui.AppGlyphs.refresh),
              title: Text(context.l10n.steamUpdateChecks),
              subtitle: Text(
                (_updates.disableUpdateCheck.value ?? false)
                    ? context.l10n.blockedSetting
                    : context.l10n.allowedSetting,
              ),
              value: !(_updates.disableUpdateCheck.value ?? false),
              onChanged: _updates.disableUpdateCheck.confirmed == null
                  ? null
                  : (value) => _setUpdateControl(disableUpdateCheck: !value),
            ),
            ui.ListItem<bool>.toggle(
              key: const ValueKey('disable-steam-forced-update'),
              leading: const ui.GlyphIcon(ui.AppGlyphs.cloudDownload),
              title: Text(context.l10n.steamForcedUpdates),
              subtitle: Text(
                (_updates.disableForcedUpdate.value ?? false)
                    ? context.l10n.blockedSetting
                    : context.l10n.allowedSetting,
              ),
              value: !(_updates.disableForcedUpdate.value ?? false),
              onChanged: _updates.disableForcedUpdate.confirmed == null
                  ? null
                  : (value) => _setUpdateControl(disableForcedUpdate: !value),
            ),
          ],
          footer: context.l10n.steamUpdateControlDescription,
        ),
      ],
    ),
  );
}

class AboutPage extends StatefulWidget {
  const AboutPage({super.key, required this.services});

  final AppServices services;

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  bool _checking = false;
  List<AppChangelog> _changelogs = const [];

  PreferencesController get preferences => widget.services.preferences;
  SettingsStore get settings => widget.services.settings;

  @override
  void initState() {
    super.initState();
    preferences.addListener(_changed);
    _loadChangelogs();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _loadChangelogs() async {
    try {
      final data = await rootBundle.loadString('CHANGELOG.md');
      final changelogs = parseAppChangelogs(data);
      if (mounted) setState(() => _changelogs = changelogs);
    } on Object catch (error) {
      debugPrint('Could not load CHANGELOG.md: $error');
    }
  }

  @override
  void dispose() {
    preferences.removeListener(_changed);
    super.dispose();
  }

  Future<void> _checkUpdate() async {
    setState(() => _checking = true);
    try {
      final release = await preferences.checkUpdates();
      if (!mounted) return;
      if (release == null) {
        ui.showAppFeedback(
          context,
          context.l10n.youAreUsingTheLatestPublishedVersion,
          level: ui.MessageLevel.success,
        );
      } else {
        await _showRelease(release);
      }
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _showRelease(ApplicationRelease release) async {
    await showApplicationUpdateFlow(
      context: context,
      services: widget.services,
      release: release,
    );
  }

  Future<void> _showChangelogHistory() async {
    await ui.showModalSideSheet<void>(
      context: context,
      builder: (sheetContext) => ChangelogHistorySheet(changelogs: _changelogs),
    );
  }

  @override
  Widget build(BuildContext context) => ui.CommonScaffold(
    title: context.l10n.aboutFlsteamlua,
    isLoading: _checking || preferences.isCheckingUpdate,
    body: ListView(
      padding: ui.CommonScrollBar.pageContentPadding(
        context,
        horizontal: 16,
        top: ui.pageContentTopInset,
        bottom: 20 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 28),
          child: Column(
            children: [
              Image.asset(
                'assets/branding/app.png',
                width: 96,
                height: 96,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const SizedBox.square(
                  dimension: 96,
                  child: ui.GlyphIcon(ui.AppGlyphs.appsList, size: 40),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'FlSteamLua',
                style: ui.AppTextStyle.title2.of(context, emphasized: true),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ui.DashboardChip(
                    label: 'v$appVersion',
                    tone: ui.DashboardChipTone.ok,
                  ),
                  const ui.DashboardChip(label: 'GPL-3.0'),
                ],
              ),
              const SizedBox(height: 16),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Text(
                  context
                      .l10n
                      .anOpenSourceDesktopCompanionForYourLibraryAchievementsAndSaves,
                  textAlign: TextAlign.center,
                  style: ui.AppTextStyle.subheadline
                      .of(context)
                      .copyWith(
                        color: context.colorScheme.onSurfaceVariant,
                        height: 1.5,
                      ),
                ),
              ),
            ],
          ),
        ),
        ui.generateSection(
          title: context.l10n.applicationUpdates,
          items: [
            ui.ListItem<RepositoryHost>.options(
              key: const ValueKey('app-update-source'),
              leading: const ui.GlyphIcon(ui.AppGlyphs.link),
              title: Text(context.l10n.appUpdateSource),
              options: RepositoryHost.values,
              value: settings.appUpdateSource,
              textBuilder: (source) => source == RepositoryHost.gitee
                  ? context.l10n.giteeSource
                  : context.l10n.githubSource,
              onChanged: _checking || preferences.isCheckingUpdate
                  ? null
                  : (source) => showAction(
                      context,
                      () => settings.set('appUpdateSource', source.name),
                    ),
            ),
            ui.ListItem<void>(
              key: const ValueKey('check-update'),
              leading: const ui.GlyphIcon(ui.AppGlyphs.cloudDownload),
              title: Text(context.l10n.checkForUpdates),
              subtitle: Text('v$appVersion'),
              onTap: _checking || preferences.isCheckingUpdate
                  ? null
                  : _checkUpdate,
              trailing: _checking || preferences.isCheckingUpdate
                  ? const SizedBox.square(
                      dimension: 18,
                      child: ui.CommonCircleLoading(size: 18),
                    )
                  : const ui.GlyphIcon(ui.AppGlyphs.refresh, size: 18),
            ),
            ui.ListItem<void>(
              key: const ValueKey('view-changelog-history'),
              leading: const ui.GlyphIcon(ui.AppGlyphs.clock),
              title: Text(context.l10n.viewChangelogHistory),
              onTap: _changelogs.isEmpty ? null : _showChangelogHistory,
              trailing: const ui.GlyphIcon(
                ui.AppGlyphs.chevronForward,
                size: 18,
              ),
            ),
          ],
        ),
        if (preferences.updateError != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: ui.CommonCard(
              isError: true,
              inert: true,
              padding: const EdgeInsets.all(16),
              child: SelectableText('${preferences.updateError}'),
            ),
          ),
        ui.generateSection(
          title: context.l10n.other,
          items: [
            ui.ListItem<void>(
              key: const ValueKey('feedback-group-entry'),
              leading: const ui.GlyphIcon(ui.AppGlyphs.send),
              title: Text(context.l10n.feedbackGroup),
              subtitle: const Text('QQ $feedbackGroupNumber'),
              onTap: () => showFeedbackGroupSheet(context),
              trailing: const ui.GlyphIcon(
                ui.AppGlyphs.chevronForward,
                size: 18,
              ),
            ),
            ui.ListItem<void>(
              key: const ValueKey('support-author-entry'),
              leading: const ui.GlyphIcon(ui.AppGlyphs.coffee),
              title: Text(context.l10n.supportAuthor),
              onTap: () => showSupportAuthorSheet(context),
              trailing: const ui.GlyphIcon(
                ui.AppGlyphs.chevronForward,
                size: 18,
              ),
            ),
            ui.ListItem<void>(
              key: const ValueKey('open-licenses'),
              leading: const ui.GlyphIcon(ui.AppGlyphs.resources),
              title: Text(context.l10n.openSourceLicenses),
              onTap: () => Navigator.of(context).push(
                ui.buildAppPageRoute<void>(
                  builder: (_) => const ui.AppLicensePage(),
                ),
              ),
              trailing: const ui.GlyphIcon(
                ui.AppGlyphs.chevronForward,
                size: 18,
              ),
            ),
            ui.ListItem<void>(
              leading: const ui.GlyphIcon(ui.AppGlyphs.code),
              title: const Text('FlClash'),
              onTap: () => showAction(context, () async {
                if (!await launchUrl(
                  Uri.parse('https://github.com/chen08209/FlClash'),
                  mode: LaunchMode.externalApplication,
                )) {
                  throw StateError('Cannot open FlClash');
                }
              }),
              trailing: const ui.GlyphIcon(ui.AppGlyphs.openExternal, size: 18),
            ),
            ui.ListItem<void>(
              leading: const ui.GlyphIcon(ui.AppGlyphs.clock),
              title: const Text('Fluent-Steam-Lua'),
              onTap: () => showAction(context, () async {
                if (!await launchUrl(
                  Uri.parse('https://github.com/huanyuejue/Fluent-Steam-Lua'),
                  mode: LaunchMode.externalApplication,
                )) {
                  throw StateError('Cannot open Fluent-Steam-Lua');
                }
              }),
              trailing: const ui.GlyphIcon(ui.AppGlyphs.openExternal, size: 18),
            ),
          ],
        ),
      ],
    ),
  );
}

class ChangelogHistorySheet extends StatelessWidget {
  const ChangelogHistorySheet({super.key, required this.changelogs});

  final List<AppChangelog> changelogs;

  @override
  Widget build(BuildContext context) => ui.SideSheetScaffold(
    title: context.l10n.viewChangelogHistory,
    body: ListView.separated(
      padding: EdgeInsets.fromLTRB(
        24,
        ui.SideSheetScaffold.headerHeight + 16,
        24,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      itemCount: changelogs.length,
      separatorBuilder: (_, _) => const Divider(height: 28),
      itemBuilder: (context, index) {
        final changelog = changelogs[index];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'v${changelog.version}',
                  style: ui.AppTextStyle.headline.of(context),
                ),
                if (changelog.date case final date?) ui.MetaChip(label: date),
              ],
            ),
            const SizedBox(height: 12),
            LocalReleaseNotes(changelog: changelog),
          ],
        );
      },
    ),
  );
}

class ReleaseSheet extends StatelessWidget {
  const ReleaseSheet({super.key, required this.release});

  final ApplicationRelease release;

  @override
  Widget build(BuildContext context) => ui.UpdateReleaseSheet(
    title: 'FlSteamLua',
    version: release.version,
    currentVersion: appVersion,
    notes: release.notes,
    releaseUrl: release.url,
    publishedAt: release.publishedAt,
    onDownload: release.windowsAsset == null
        ? null
        : () => Navigator.pop(context, true),
  );
}

class LocalReleaseNotes extends StatelessWidget {
  const LocalReleaseNotes({super.key, required this.changelog});

  final AppChangelog changelog;

  @override
  Widget build(BuildContext context) {
    final language = Localizations.localeOf(context).languageCode;
    final displayMarkdown = language == 'zh'
        ? _localizedSection(changelog.markdown, '中文', 'English')
        : _localizedSection(changelog.markdown, 'English');
    return ui.ReleaseNotes(
      data: displayMarkdown,
      baseUrl: Uri.https(
        'github.com',
        '/$appRepository/releases/tag/v${changelog.version}',
      ),
    );
  }

  String _localizedSection(
    String markdown,
    String language, [
    String? nextLanguage,
  ]) {
    final heading = '### $language';
    final start = markdown.indexOf(heading);
    if (start < 0) return markdown;
    final contentStart = start + heading.length;
    final next = nextLanguage == null
        ? markdown.length
        : markdown.indexOf('### $nextLanguage', contentStart);
    return markdown
        .substring(contentStart, next < 0 ? markdown.length : next)
        .trim();
  }
}
