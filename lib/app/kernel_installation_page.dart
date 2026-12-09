import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/feedback.dart' as appui;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../features/kernel/kernel_recovery_sheet.dart';
import '../features/kernel/kernel_service.dart';
import '../features/steam/steam_close_action.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import 'app_services.dart';
import 'widgets.dart';

class KernelInstallationPage extends StatefulWidget {
  const KernelInstallationPage({super.key, required this.services});

  final AppServices services;

  @override
  State<KernelInstallationPage> createState() => _KernelInstallationPageState();
}

class _KernelInstallationPageState extends State<KernelInstallationPage> {
  bool _busy = false;
  String? _shortcutPath;

  AppServices get services => widget.services;

  String _modeTitle(BuildContext context, KernelInstallMode mode) =>
      switch (mode) {
        KernelInstallMode.steamDirectory =>
          context.l10n.steamDirectoryInstallation,
        KernelInstallMode.dedicatedDirectory =>
          context.l10n.flSteamLuaDirectoryInstallation,
      };

  String _modeDescription(BuildContext context, KernelInstallMode mode) =>
      switch (mode) {
        KernelInstallMode.steamDirectory =>
          context.l10n.steamDirectoryInstallationDescription,
        KernelInstallMode.dedicatedDirectory =>
          context.l10n.flSteamLuaDirectoryInstallationDescription,
      };

  Future<void> _setMode(KernelInstallMode mode) async {
    if (_busy || services.kernel.installMode == mode) return;
    if (!await confirmAndStopSteam(context, services.library.processActions)) {
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    await showAction(
      context,
      () => services.tasks.run(context.l10n.installationMode, (task) async {
        await services.kernel.setInstallMode(mode, context: task);
        try {
          await services.library.scan(context: task);
          await services.cloud.refresh(includeRemote: false);
          await services.lanTransfer.refreshDirectories();
        } catch (_) {}
      }),
      success: context.l10n.kernelInstallationChanged,
    );
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _createShortcut() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final path = await services.tasks.run(
        context.l10n.createKernelLaunchShortcut,
        (_) => services.kernel.createDedicatedLaunchShortcut(),
      );
      if (!mounted) return;
      setState(() => _shortcutPath = path);
      appui.showAppSuccess(
        context,
        context.l10n.kernelLaunchShortcutCreated(path),
      );
    } catch (error) {
      if (mounted) appui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: services.kernel,
    builder: (context, _) {
      final selected = services.kernel.installMode;
      final dedicated = selected == KernelInstallMode.dedicatedDirectory;
      return flapp.AppScaffold(
        title: context.l10n.installationMode,
        isLoading: _busy,
        actions: [
          flapp.DashboardIconButton(
            key: const ValueKey('kernel-installation-recovery'),
            tooltip: context.l10n.kernelRecoveryHistory,
            glyph: flapp.AppGlyphs.clock,
            onPressed: _busy
                ? null
                : () async {
                    await showKernelRecoverySheet(
                      context: context,
                      service: services.kernel,
                      tasks: services.tasks,
                      steamProcess: services.library.processActions,
                      kind: KernelRecoveryKind.installation,
                    );
                    if (mounted) setState(() {});
                  },
          ),
        ],
        body: ListView(
          padding: ui.Scrollbar.pageContentPadding(
            context,
            top: flapp.pageContentTopInset,
            bottom: 20 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            ui.generateSection(
              title: context.l10n.installationLocation,
              footer: dedicated ? context.l10n.dedicatedLaunchRequired : null,
              items: [
                for (final mode in KernelInstallMode.values)
                  ui.DecorationListItem(
                    key: ValueKey('kernel-install-${mode.name}'),
                    leading: ui.GlyphIcon(
                      mode == KernelInstallMode.steamDirectory
                          ? flapp.AppGlyphs.resources
                          : flapp.AppGlyphs.memory,
                      size: 20,
                    ),
                    title: Text(_modeTitle(context, mode)),
                    subtitle: Text(_modeDescription(context, mode)),
                    onPressed: _busy || selected == mode
                        ? null
                        : () => _setMode(mode),
                    trailing: selected == mode
                        ? const ui.SelectionCheck()
                        : null,
                  ),
              ],
            ),
            ui.generateSection(
              title: context.l10n.kernelInstallationDirectory,
              items: [
                ui.DecorationListItem(
                  leading: const ui.GlyphIcon(flapp.AppGlyphs.profiles),
                  title: Text(context.l10n.kernelInstallationDirectory),
                  subtitle: services.kernel.installRoot.isEmpty
                      ? Text(context.l10n.selectYourSteamFolderInSettingsFirst)
                      : SelectableText(services.kernel.installRoot),
                ),
              ],
            ),
            if (dedicated)
              ui.generateSection(
                title: context.l10n.dedicatedLaunch,
                footer: context.l10n.createKernelLaunchShortcutDescription,
                items: [
                  ui.DecorationListItem(
                    key: const ValueKey('create-kernel-launch-shortcut'),
                    leading: const ui.GlyphIcon(flapp.AppGlyphs.openExternal),
                    title: Text(context.l10n.createKernelLaunchShortcut),
                    subtitle: _shortcutPath == null
                        ? Text(
                            context.l10n.createKernelLaunchShortcutDescription,
                          )
                        : SelectableText(_shortcutPath!),
                    onPressed: _busy ? null : _createShortcut,
                    trailing: const ui.GlyphIcon(
                      flapp.AppGlyphs.chevronForward,
                      size: 18,
                    ),
                  ),
                ],
              ),
          ],
        ),
      );
    },
  );
}
