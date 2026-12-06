import 'package:path/path.dart' as p;

import '../../core/app_paths.dart';
import '../../core/settings_store.dart';
import 'kernel_models.dart';

String defaultDedicatedKernelRoot([AppPaths? paths]) =>
    (paths ?? AppPaths.platform()).file('ost');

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
      p.absolute(dedicatedRoot ?? defaultDedicatedKernelRoot(settings.paths)),
    );
  }
  return settings.steamPath;
}
