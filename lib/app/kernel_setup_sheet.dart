import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/feedback.dart' as appui;

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../features/cloud/cloud_redirect_plugin_page.dart';
import '../features/cloud/cloud_storage_page.dart';
import '../features/kernel/kernel_settings_page.dart';
import '../features/kernel/kernel_setup_panel.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import 'app_services.dart';
import 'settings_page.dart' show SteamFilesPage;

Future<void> showKernelSetupSheet(
  BuildContext context, {
  required AppServices services,
  required ValueChanged<Widget> onOpenPage,
}) async {
  final page = await ui.showModalSideSheet<Widget>(
    context: context,
    builder: (_) => KernelSetupSheet(services: services),
  );
  if (context.mounted && page != null) onOpenPage(page);
}

class KernelSetupSheet extends StatefulWidget {
  const KernelSetupSheet({super.key, required this.services});
  final AppServices services;

  @override
  State<KernelSetupSheet> createState() => _KernelSetupSheetState();
}

class _KernelSetupSheetState extends State<KernelSetupSheet> {
  bool _loading = true;
  bool _steamAvailable = false;
  final _scroll = ScrollController();
  AppServices get services => widget.services;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    try {
      final available = await File(
        p.join(services.settings.steamPath, 'steam.exe'),
      ).exists();
      await services.kernelSetup.refresh();
      if (mounted) setState(() => _steamAvailable = available);
    } catch (error) {
      if (mounted) appui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _open(Widget page) => Navigator.of(context).pop(page);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: services.kernelSetup,
    builder: (context, _) => flapp.SideSheetScaffold(
      key: const ValueKey('kernel-setup-sheet'),
      title: context.l10n.setupTitle,
      actions: [
        flapp.SideSheetHeaderButton(
          icon: _loading
              ? const ui.ActivityIndicator(size: 22)
              : const ui.GlyphIcon(flapp.AppGlyphs.refresh, size: 22),
          tooltip: context.l10n.refresh,
          onPressed: services.kernelSetup.busy || _loading ? null : _refresh,
        ),
      ],
      body: ui.Scrollbar(
        controller: _scroll,
        child: ListView(
          controller: _scroll,
          padding: ui.Scrollbar.pageContentPadding(
            context,
            top: flapp.SideSheetScaffold.headerHeight + 16,
            bottom: 24,
          ),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    KernelSetupPanel(
                      service: services.kernelSetup,
                      tasks: services.tasks,
                      steamProcess: services.library.processActions,
                      steamAvailable: _steamAvailable && !_loading,
                    ),
                    ui.generateSection(
                      items: [
                        _link(
                          context.l10n.steamInstallationFolder,
                          services.settings.steamPath,
                          flapp.AppGlyphs.resources,
                          () => _open(SteamFilesPage(services: services)),
                        ),
                        _link(
                          context.l10n.setupAdvanced,
                          null,
                          flapp.AppGlyphs.wrench,
                          () => _open(
                            KernelSettingsPage(
                              service: services.kernel,
                              tasks: services.tasks,
                              settings: services.settings,
                              steamProcess: services.library.processActions,
                            ),
                          ),
                        ),
                        _link(
                          context.l10n.cloudRedirectPlugin,
                          null,
                          flapp.AppGlyphs.cloudSync,
                          () => _open(
                            CloudRedirectPluginPage(
                              service: services.cloud,
                              tasks: services.tasks,
                              steamProcess: services.library.processActions,
                            ),
                          ),
                        ),
                        _link(
                          context.l10n.cloudStorages,
                          null,
                          flapp.AppGlyphs.cloudDownload,
                          () => _open(
                            CloudStoragePage(
                              service: services.cloud,
                              tasks: services.tasks,
                              steam: services.library.processActions,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _link(
    String title,
    String? subtitle,
    ui.Glyph glyph,
    VoidCallback onPressed,
  ) => ui.DecorationListItem(
    leading: ui.GlyphIcon(glyph),
    title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
    subtitle: subtitle == null
        ? null
        : Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
    onPressed: services.kernelSetup.busy ? null : onPressed,
    trailing: const ui.GlyphIcon(flapp.AppGlyphs.chevronForward, size: 18),
  );
}
