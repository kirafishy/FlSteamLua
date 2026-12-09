import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/feedback.dart' as appui;
import 'package:fl_steam_lua/app/presentation/window_header.dart' as appui;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core/settings_store.dart';
import '../core/steam_client_status.dart';
import '../features/cloud/cloud_models.dart';
import '../features/kernel/kernel_models.dart';
import '../features/preferences/settings_controller.dart';

import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:fl_steam_lua/app/presentation/steam_logo.dart';

import 'app_services.dart';
import 'kernel_setup_sheet.dart';

class AppWindowHeader extends StatefulWidget {
  const AppWindowHeader({
    super.key,
    required this.services,
    required this.onOpenPage,
  });
  final AppServices services;
  final ValueChanged<Widget> onOpenPage;

  @override
  State<AppWindowHeader> createState() => _AppWindowHeaderState();
}

class _AppWindowHeaderState extends State<AppWindowHeader> {
  bool _kernelReading = false, _cloudReading = false;
  bool _kernelReadFailed = false, _cloudReadFailed = false;
  late (String, String) _location;
  int _generation = 0;

  (String, String) get _currentLocation =>
      (widget.services.settings.steamPath, widget.services.kernel.installRoot);

  @override
  void initState() {
    super.initState();
    _location = _currentLocation;
    _kernelReadFailed = widget.services.startupErrors.any(
      (error) => error.startsWith('Kernel:'),
    );
    _cloudReadFailed = widget.services.startupErrors.any(
      (error) => error.startsWith('Cloud:'),
    );
    widget.services.settings.addListener(_settingsChanged);
    widget.services.kernel.addListener(_kernelChanged);
    widget.services.cloud.addListener(_cloudChanged);
  }

  void _settingsChanged() {
    if (_location == _currentLocation) return;
    _location = _currentLocation;
    setState(() {
      _kernelReading = true;
      _cloudReading = true;
    });
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final generation = ++_generation;
    Future<void> read(
      Future<void> Function() action,
      void Function(bool) update,
    ) async {
      var failed = false;
      try {
        await action();
      } catch (_) {
        failed = true;
      }
      if (mounted && generation == _generation) setState(() => update(failed));
    }

    await Future.wait([
      read(widget.services.kernel.refreshInstallation, (failed) {
        _kernelReading = false;
        _kernelReadFailed = failed;
      }),
      read(widget.services.cloud.refreshStatus, (failed) {
        _cloudReading = false;
        _cloudReadFailed = failed;
      }),
    ]);
  }

  void _kernelChanged() => setState(() => _kernelReadFailed = false);
  void _cloudChanged() => setState(() => _cloudReadFailed = false);

  @override
  void dispose() {
    widget.services.settings.removeListener(_settingsChanged);
    widget.services.kernel.removeListener(_kernelChanged);
    widget.services.cloud.removeListener(_cloudChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => appui.WindowHeader(
    actions: [ThemeModeButton(settings: widget.services.settings)],
    leading: KernelPluginStatusIndicator(
      kernel: widget.services.kernel.installed,
      cloud: widget.services.cloud.status,
      kernelReading: _kernelReading,
      cloudReading: _cloudReading,
      kernelReadFailed: _kernelReadFailed,
      cloudReadFailed: _cloudReadFailed,
      steamStatus: widget.services.steamStatus,
      onSetup: () => showKernelSetupSheet(
        context,
        services: widget.services,
        onOpenPage: widget.onOpenPage,
      ),
    ),
  );
}

class ThemeModeButton extends StatefulWidget {
  const ThemeModeButton({super.key, required this.settings});

  final SettingsStore settings;

  @override
  State<ThemeModeButton> createState() => _ThemeModeButtonState();
}

class _ThemeModeButtonState extends State<ThemeModeButton> {
  final _buttonKey = GlobalKey();
  Offset? _pointerOrigin;
  bool _switching = false;

  Future<void> _toggle() async {
    final box = _buttonKey.currentContext!.findRenderObject()! as RenderBox;
    final origin =
        _pointerOrigin ?? box.localToGlobal(box.size.center(Offset.zero));
    _pointerOrigin = null;
    final mode = Theme.of(context).brightness == Brightness.dark
        ? 'light'
        : 'dark';
    setState(() => _switching = true);
    try {
      await flapp.ThemeTransition.revealFrom(
        context,
        origin: origin,
        change: () async => unawaited(_saveTheme(mode)),
      );
    } catch (error) {
      if (mounted) appui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  Future<void> _saveTheme(String mode) async {
    try {
      await SettingsController.forStore(widget.settings).theme.set(mode);
    } catch (error) {
      if (mounted) appui.showAppError(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Listener(
      onPointerDown: (event) => _pointerOrigin = event.position,
      onPointerUp: (_) => scheduleMicrotask(() => _pointerOrigin = null),
      onPointerCancel: (_) => _pointerOrigin = null,
      child: appui.WindowHeaderButton(
        key: _buttonKey,
        tooltip: dark
            ? context.l10n.switchToLightTheme
            : context.l10n.switchToDarkTheme,
        onPressed: _switching ? null : _toggle,
        icon: ui.GlyphIcon(
          dark ? flapp.AppGlyphs.sun : flapp.AppGlyphs.moon,
          key: const ValueKey('caption-theme-icon'),
          size: 16,
        ),
      ),
    );
  }
}

class KernelPluginStatusIndicator extends StatelessWidget {
  const KernelPluginStatusIndicator({
    super.key,
    required this.kernel,
    required this.cloud,
    this.kernelReading = false,
    this.cloudReading = false,
    this.kernelReadFailed = false,
    this.cloudReadFailed = false,
    this.steamStatus,
    this.onSetup,
  });

  final KernelInstallation kernel;
  final CloudStatus cloud;
  final bool kernelReading, cloudReading, kernelReadFailed, cloudReadFailed;
  final SteamClientStatus? steamStatus;
  final VoidCallback? onSetup;

  @override
  Widget build(BuildContext context) {
    final texts = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final kernelState = !kernel.installed
        ? texts.kernelStateNotInstalled
        : kernel.disabled
        ? texts.kernelStateDisabled
        : switch (kernel.entryState) {
            InjectionEntryState.none => texts.kernelStateMissingEntry,
            InjectionEntryState.bothActive => texts.kernelStateConflict,
            _ =>
              kernel.enabled
                  ? texts.configurationEnabled
                  : texts.kernelStateDisabled,
          };
    final pluginState = !cloud.pluginInstalled
        ? texts.notInstalled
        : cloud.enabled
        ? texts.configurationEnabled
        : texts.disabled;
    final kernelColor = kernelReading
        ? colors.onSurfaceVariant
        : kernelReadFailed
        ? colors.warning
        : !kernel.installed
        ? colors.error
        : !kernel.enabled
        ? colors.warning
        : colors.success;
    final cloudColor = cloudReading
        ? colors.onSurfaceVariant
        : cloudReadFailed
        ? colors.warning
        : !cloud.pluginInstalled
        ? colors.error
        : !cloud.enabled
        ? colors.warning
        : colors.success;
    final kernelDetails = texts.captionKernelDetails(
      kernelReading
          ? texts.captionStatusChecking
          : kernelReadFailed
          ? texts.captionStatusReadFailed
          : '${kernel.version == null ? '' : '${kernel.version} · '}$kernelState',
    );
    final cloudDetails = texts.captionCloudDetails(
      cloudReading
          ? texts.captionStatusChecking
          : cloudReadFailed
          ? texts.captionStatusReadFailed
          : pluginState,
    );
    return Padding(
      key: const ValueKey('caption-component-status'),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 10,
        children: [
          Tooltip(
            message: kernelDetails,
            child: ui.PressRegion(
              key: const ValueKey('caption-kernel-status'),
              shape: ui.AppShape.circle,
              overlay: ui.PressRegion.hoverOverlay,
              onTap: onSetup,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: ui.GlyphIcon(
                  flapp.AppGlyphs.memory,
                  key: const ValueKey('caption-kernel-status-icon'),
                  size: 16,
                  color: kernelColor,
                ),
              ),
            ),
          ),
          Tooltip(
            message: cloudDetails,
            child: ui.PressRegion(
              key: const ValueKey('caption-cloud-status'),
              shape: ui.AppShape.circle,
              overlay: ui.PressRegion.hoverOverlay,
              onTap: onSetup,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: ui.GlyphIcon(
                  flapp.AppGlyphs.cloudSync,
                  key: const ValueKey('caption-cloud-status-icon'),
                  size: 16,
                  color: cloudColor,
                ),
              ),
            ),
          ),
          if (steamStatus case final status?)
            SteamClientStatusButton(status: status),
        ],
      ),
    );
  }
}

class SteamClientStatusButton extends StatelessWidget {
  const SteamClientStatusButton({super.key, required this.status});

  final SteamClientStatus status;

  Future<void> _activate(BuildContext context) async {
    try {
      await status.activate();
    } catch (error) {
      if (context.mounted) appui.showAppError(context, error);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: status,
    builder: (context, _) {
      final texts = context.l10n;
      final colors = Theme.of(context).colorScheme;
      final color = status.running == null
          ? colors.onSurfaceVariant
          : status.running!
          ? colors.success
          : colors.error;
      final tooltip = [
        if (status.busy)
          texts.captionSteamBusy
        else if (status.error != null)
          texts.captionSteamStatusFailed
        else if (status.running == null)
          texts.captionStatusChecking
        else if (status.running!)
          texts.captionSteamRunning
        else
          texts.captionSteamStopped,
      ].join('\n');
      return SizedBox(
        width: 26,
        height: 26,
        child: IconButton(
          key: const ValueKey('caption-steam-status'),
          tooltip: tooltip,
          style: const ButtonStyle(
            padding: EdgeInsets.all(4),
            minimumSize: Size.square(26),
            fixedSize: Size.square(26),
            tapTargetSize: TapTargetSize.shrinkWrap,
          ),
          onPressed: status.busy ? null : () => _activate(context),
          icon: SteamLogo(
            key: const ValueKey('caption-steam-status-icon'),
            color: color,
          ),
        ),
      );
    },
  );
}
