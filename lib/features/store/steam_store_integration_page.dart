import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/feedback.dart' as appui;
import 'package:fl_steam_lua/app/presentation/dialogs.dart' as appui;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../platform/desktop/folder_launcher.dart';
import '../../platform/desktop/store_integration.dart';
import '../../platform/desktop/store_extension_installer.dart';
import 'steam_extension_guide_sheet.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

class SteamStoreIntegrationPage extends StatefulWidget {
  const SteamStoreIntegrationPage({
    super.key,
    this.integration,
    this.extensions,
  });

  final StoreIntegration? integration;
  final StoreExtensionInstaller? extensions;

  @override
  State<SteamStoreIntegrationPage> createState() =>
      _SteamStoreIntegrationPageState();
}

class _SteamStoreIntegrationPageState extends State<SteamStoreIntegrationPage> {
  late final _integration = widget.integration ?? StoreIntegration();
  late final _extensions =
      widget.extensions ??
      StoreExtensionInstaller(executable: _integration.executable);
  bool _busy = true;
  bool _loaded = false;
  bool _enabled = false;
  bool _hasExtension = false;
  bool _hasSteamPackage = false;
  bool _hasSteamDeployment = false;
  bool _steamRegistered = false;
  bool _nativeHostRegistered = false;
  bool _browserPrepared = false;
  StoreBrowser _browser = StoreBrowser.edge;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _run(_readState);
    });
  }

  Future<void> _readState() async {
    Object? readError;
    Future<T> read<T>(Future<T> Function() action, T fallback) async {
      try {
        return await action();
      } catch (error) {
        readError ??= error;
        return fallback;
      }
    }

    final enabled = await read(_integration.isEnabled, false);
    final hasExtension = await read(_integration.hasExtension, false);
    final hasSteamPackage = await read(_extensions.hasSteamPackage, false);
    final hasSteamDeployment = await read(
      _extensions.hasSteamDeployment,
      false,
    );
    final steamRegistered = await read(_extensions.isSteamRegistered, false);
    final nativeHostRegistered = await read(
      _extensions.isNativeHostRegistered,
      false,
    );
    final browserPrepared = await read(
      () => _extensions.isBrowserPrepared(_browser),
      false,
    );
    if (!mounted) return;
    setState(() {
      _enabled = enabled;
      _hasExtension = hasExtension;
      _hasSteamPackage = hasSteamPackage;
      _hasSteamDeployment = hasSteamDeployment;
      _steamRegistered = steamRegistered;
      _nativeHostRegistered = nativeHostRegistered;
      _browserPrepared = browserPrepared;
      _loaded = true;
    });
    if (readError != null) {
      Error.throwWithStackTrace(readError!, StackTrace.current);
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted) appui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setEnabled(bool value) => _run(() async {
    await _integration.setEnabled(value);
    await _readState();
  });

  Future<void> _launch(String address) => _run(() async {
    if (!await launchUrl(
      Uri.parse(address),
      mode: LaunchMode.externalApplication,
    )) {
      if (mounted) throw StateError(context.l10n.storeIntegrationOpenFailed);
    }
  });

  Future<void> _copyAddress() => _run(() async {
    await Clipboard.setData(const ClipboardData(text: 'chrome://extensions/'));
    if (mounted) {
      appui.showAppSuccess(context, context.l10n.storeIntegrationAddressCopied);
    }
  });

  Future<void> _openExtension() => _run(() async {
    if (!await openFolder(_extensions.browserDirectory(_browser))) {
      if (mounted) throw StateError(context.l10n.storeIntegrationOpenFailed);
    }
  });

  Future<void> _installSteam() => _run(() async {
    try {
      await _extensions.installSteam();
      await _readState();
      if (mounted) {
        appui.showAppSuccess(
          context,
          context.l10n.storeIntegrationSteamRegistered,
        );
      }
    } finally {
      await _readState();
    }
  });

  Future<void> _openBrowserManager() async {
    if (!await _extensions.openBrowserManager(_browser) && mounted) {
      throw StateError(context.l10n.storeIntegrationBrowserMissing);
    }
  }

  Future<void> _testNativeHost() => _run(() async {
    await _extensions.testNativeHost();
    if (mounted) {
      appui.showAppSuccess(context, context.l10n.storeIntegrationTestPassed);
    }
  });

  Future<void> _prepareBrowser() => _run(() async {
    await _extensions.prepareBrowser(_browser);
    await _readState();
    await Clipboard.setData(
      ClipboardData(text: _extensions.browserDirectory(_browser)),
    );
    await _openBrowserManager();
    if (mounted) {
      appui.showAppSuccess(
        context,
        context.l10n.storeIntegrationBrowserPrepared,
      );
    }
  });

  Widget _info(String message) => ui.Tooltip(
    message: message,
    child: const Padding(
      padding: EdgeInsets.all(10),
      child: ui.GlyphIcon(flapp.AppGlyphs.info, size: 18),
    ),
  );

  Future<void> _uninstallSteam() async {
    final confirmed = await appui.AppDialogs.confirm(
      context,
      title: context.l10n.storeIntegrationUninstallSteam,
      message: context.l10n.storeIntegrationUninstallSteamHint,
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    await _run(() async {
      await _extensions.uninstallSteam();
      await _readState();
    });
  }

  Future<void> _removeBrowserFiles() async {
    final confirmed = await appui.AppDialogs.confirm(
      context,
      title: context.l10n.storeIntegrationRemoveBrowserFiles,
      message: context.l10n.storeIntegrationRemoveBrowserFilesHint,
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    await _run(() async {
      await _extensions.removeBrowserFiles(_browser);
      await _readState();
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = context.l10n;
    return flapp.AppScaffold(
      title: texts.steamStoreIntegration,
      isLoading: _busy,
      actions: [
        flapp.DashboardIconButton(
          key: const ValueKey('open-steam-extension-guide'),
          glyph: flapp.AppGlyphs.info,
          tooltip: texts.storeIntegrationGuide,
          onPressed: () => showSteamExtensionGuide(context),
        ),
        flapp.DashboardIconButton(
          key: const ValueKey('refresh-store-integration'),
          glyph: flapp.AppGlyphs.refresh,
          tooltip: texts.refresh,
          onPressed: _busy ? null : () => _run(_readState),
        ),
      ],
      body: ui.NullStatusSwitcher(
        isLoading: !_loaded && _busy,
        isEmpty: !_loaded && !_busy,
        nullStatus: ui.NullStatus(
          label: texts.operationFailed,
          illustration: flapp.AppIllustration.error,
          action: ui.TonalButton(
            label: texts.retry,
            onPressed: () => _run(_readState),
          ),
        ),
        child: ListView(
          padding: ui.Scrollbar.pageContentPadding(
            context,
            top: flapp.pageContentTopInset,
            bottom: 20 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            ui.generateSection(
              items: [
                flapp.ListItem<bool>.toggle(
                  key: const ValueKey('integration-enabled'),
                  leading: const ui.GlyphIcon(flapp.AppGlyphs.link),
                  title: Text(texts.storeIntegrationEnable),
                  subtitle: Text(texts.storeIntegrationEnableDescription),
                  value: _enabled,
                  onChanged: _busy ? null : _setEnabled,
                ),
                ui.DecorationListItem(
                  key: const ValueKey('store-extension-files'),
                  leading: const ui.GlyphIcon(flapp.AppGlyphs.code),
                  title: Text(texts.storeIntegrationExtensionFiles),
                  trailing: ui.MetaChip(
                    label: _hasExtension
                        ? texts.storeIntegrationFilesReady
                        : texts.storeIntegrationFilesMissing,
                  ),
                ),
              ],
              footer: _hasExtension ? null : texts.storeIntegrationMissingHint,
            ),
            ui.generateSection(
              title: texts.storeIntegrationSetup,
              items: [
                ui.DecorationListItem(
                  key: const ValueKey('install-steam-extension'),
                  leading: const ui.GlyphIcon(flapp.AppGlyphs.resources),
                  title: Text(
                    _steamRegistered
                        ? texts.storeIntegrationUpdateSteam
                        : texts.storeIntegrationInstallSteam,
                  ),
                  subtitle: Text(texts.storeIntegrationSteamInstallSummary),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ui.MetaChip(
                        label: _steamRegistered && _nativeHostRegistered
                            ? texts.storeIntegrationSteamRegistered
                            : texts.storeIntegrationNotRegistered,
                      ),
                      _info(texts.storeIntegrationSteamEnableHint),
                    ],
                  ),
                  onPressed: _busy || !_hasSteamPackage ? null : _installSteam,
                ),
                ui.DecorationListItem(
                  key: const ValueKey('open-store-test'),
                  leading: const ui.GlyphIcon(flapp.AppGlyphs.resources),
                  title: Text(texts.storeIntegrationOpenSteam),
                  subtitle: Text(texts.storeIntegrationNewTabSummary),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _info(texts.storeIntegrationNewTabHint),
                      const ui.GlyphIcon(flapp.AppGlyphs.openExternal),
                    ],
                  ),
                  onPressed: _busy ? null : () => _launch('steam://store'),
                ),
                ui.DecorationListItem(
                  key: const ValueKey('copy-extensions-url'),
                  leading: const ui.GlyphIcon(flapp.AppGlyphs.copy),
                  title: Text(texts.storeIntegrationCopyAddress),
                  subtitle: Text(texts.storeIntegrationAddressSummary),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _info(texts.storeIntegrationAddressHint),
                      const ui.GlyphIcon(flapp.AppGlyphs.copy),
                    ],
                  ),
                  onPressed: _busy ? null : _copyAddress,
                ),
              ],
            ),
            ui.generateSection(
              title: texts.storeIntegrationBrowserSetup,
              items: [
                flapp.ListItem<StoreBrowser>.options(
                  title: Text(texts.storeIntegrationBrowser),
                  options: StoreBrowser.values,
                  value: _browser,
                  textBuilder: (value) => switch (value) {
                    StoreBrowser.edge => texts.storeIntegrationEdge,
                    StoreBrowser.chrome => texts.storeIntegrationChrome,
                  },
                  onChanged: _busy
                      ? null
                      : (value) => _run(() async {
                          setState(() => _browser = value);
                          await _readState();
                        }),
                ),
                ui.DecorationListItem(
                  key: const ValueKey('install-browser-extension'),
                  leading: const ui.GlyphIcon(flapp.AppGlyphs.openExternal),
                  title: Text(texts.storeIntegrationInstallBrowser),
                  subtitle: Text(texts.storeIntegrationBrowserInstallSummary),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ui.MetaChip(
                        label: _browserPrepared
                            ? texts.storeIntegrationBrowserPrepared
                            : texts.storeIntegrationNotPrepared,
                      ),
                      _info(texts.storeIntegrationBrowserInstallHint),
                    ],
                  ),
                  onPressed: _busy || !_hasExtension ? null : _prepareBrowser,
                ),
                ui.DecorationListItem(
                  key: const ValueKey('open-extension-folder'),
                  leading: const ui.GlyphIcon(flapp.AppGlyphs.layers),
                  title: Text(texts.storeIntegrationOpenFolder),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _info(texts.storeIntegrationRefreshHint),
                      const ui.GlyphIcon(flapp.AppGlyphs.openExternal),
                    ],
                  ),
                  onPressed: _busy || !_browserPrepared ? null : _openExtension,
                ),
              ],
            ),
            ui.generateSection(
              title: texts.storeIntegrationUninstall,
              items: [
                ui.DecorationListItem(
                  key: const ValueKey('uninstall-steam-extension'),
                  leading: const ui.GlyphIcon(flapp.AppGlyphs.delete),
                  title: Text(texts.storeIntegrationUninstallSteam),
                  trailing: _info(texts.storeIntegrationUninstallSteamHint),
                  onPressed:
                      _busy ||
                          (!_steamRegistered &&
                              !_nativeHostRegistered &&
                              !_hasSteamDeployment)
                      ? null
                      : _uninstallSteam,
                ),
                ui.DecorationListItem(
                  key: const ValueKey('uninstall-browser-extension'),
                  leading: const ui.GlyphIcon(flapp.AppGlyphs.openExternal),
                  title: Text(texts.storeIntegrationUninstallBrowser),
                  trailing: _info(texts.storeIntegrationUninstallBrowserHint),
                  onPressed: _busy ? null : () => _run(_openBrowserManager),
                ),
                ui.DecorationListItem(
                  key: const ValueKey('remove-browser-extension-files'),
                  leading: const ui.GlyphIcon(flapp.AppGlyphs.delete),
                  title: Text(texts.storeIntegrationRemoveBrowserFiles),
                  trailing: _info(texts.storeIntegrationRemoveBrowserFilesHint),
                  onPressed: _busy || !_browserPrepared
                      ? null
                      : _removeBrowserFiles,
                ),
              ],
            ),
            ui.generateSection(
              items: [
                ui.DecorationListItem(
                  key: const ValueKey('test-store-activation'),
                  leading: const ui.GlyphIcon(flapp.AppGlyphs.connections),
                  title: Text(texts.storeIntegrationTest),
                  subtitle: Text(texts.storeIntegrationTestHint),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _info(texts.storeIntegrationTestDetail),
                      const ui.GlyphIcon(flapp.AppGlyphs.chevronForward),
                    ],
                  ),
                  onPressed: _busy || !_hasSteamPackage
                      ? null
                      : _testNativeHost,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
