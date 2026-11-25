import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/settings_store.dart';
import 'kernel_models.dart';

String defaultDedicatedKernelRoot() {
  final localAppData = Platform.environment['LOCALAPPDATA'];
  if (localAppData != null && localAppData.trim().isNotEmpty) {
    return p.normalize(p.join(localAppData, 'FlSteamLua', 'ost'));
  }
  final profile = Platform.environment['USERPROFILE'];
  if (Platform.isWindows && profile != null && profile.trim().isNotEmpty) {
    return p.normalize(
      p.join(profile, 'AppData', 'Local', 'FlSteamLua', 'ost'),
    );
  }
  final home =
      Platform.environment['HOME'] ??
      Platform.environment['USERPROFILE'] ??
      Directory.current.path;
  return p.normalize(
    p.join(
      Platform.environment['XDG_DATA_HOME'] ?? p.join(home, '.local', 'share'),
      'FlSteamLua',
      'ost',
    ),
  );
}

KernelInstallMode kernelInstallModeOf(SettingsStore settings) {
  final value = settings.get<String>(
    'kernelInstallMode',
    KernelInstallMode.steamDirectory.name,
  );
  return KernelInstallMode.values
          .where((mode) => mode.name == value)
          .firstOrNull ??
      KernelInstallMode.steamDirectory;
}

String kernelInstallRootOf(SettingsStore settings, {String? dedicatedRoot}) {
  if (kernelInstallModeOf(settings) == KernelInstallMode.dedicatedDirectory) {
    return p.normalize(
      p.absolute(dedicatedRoot ?? defaultDedicatedKernelRoot()),
    );
  }
  return settings.steamPath;
}
