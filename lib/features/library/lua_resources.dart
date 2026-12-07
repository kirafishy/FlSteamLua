import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/resource_coordinator.dart';
import '../../core/settings_store.dart';
import '../kernel/kernel_install_paths.dart';

/// Lua files share identity across their enabled/disabled and custom locations.
abstract final class LuaResources {
  static String rootOf(
    SettingsStore settings, {
    String? dedicatedRoot,
    String? detectedSteam,
  }) {
    var root = kernelInstallRootOf(settings, dedicatedRoot: dedicatedRoot);
    if (root.isEmpty) root = detectedSteam ?? settings.paths.root;
    final full = p.normalize(p.absolute(root));
    return Platform.isWindows ? full.toLowerCase() : full;
  }

  static ResourceScope root(String normalizedRoot) =>
      ResourceScope.named('lua', [normalizedRoot]);

  static ResourceScope app(String root, int appId) =>
      ResourceScope.named('lua', [root, '$appId']);
}
