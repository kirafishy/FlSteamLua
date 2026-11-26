import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/kernel/kernel_config.dart';
import 'package:fl_steam_lua/features/kernel/kernel_service.dart';
import 'package:fl_steam_lua/features/library/lua_directories.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

class _CancelAfterSourceMoved extends TaskContext {
  _CancelAfterSourceMoved(this.source)
    : super(TaskProgress('mode-switch', 'Mode switch'), () {});

  final File source;

  @override
  void checkCancelled() {
    if (!source.existsSync()) throw const TaskCancelled();
  }
}

class _FailingModeSettings extends SettingsStore {
  _FailingModeSettings(super.paths);

  bool failModeChange = false;

  @override
  Future<void> set(String key, Object? value) {
    if (failModeChange && key == 'kernelInstallMode') {
      return Future.error(
        const FileSystemException('Fixture settings failure'),
      );
    }
    return super.set(key, value);
  }
}

void main() {
  late Directory temp;
  late Directory steam;
  late Directory dedicated;
  late _FailingModeSettings settings;
  late KernelService kernel;
  late int removedShortcuts;

  Future<File> write(String path, String content) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    return file.writeAsString(content);
  }

  setUp(() async {
    removedShortcuts = 0;
    temp = await Directory.systemTemp.createTemp('kernel-install-mode-');
    steam = await Directory(p.join(temp.path, 'Steam')).create();
    dedicated = Directory(p.join(temp.path, 'ost'));
    await write(p.join(steam.path, 'steam.exe'), 'fixture');
    final paths = AppPaths(p.join(temp.path, 'application'));
    await paths.initialize();
    settings = _FailingModeSettings(paths);
    await settings.set('steamPath', steam.path);
    kernel = KernelService(
      paths: paths,
      settings: settings,
      dedicatedRoot: dedicated.path,
      removeDedicatedShortcut: () async {
        removedShortcuts++;
      },
      isSteamRunning: () async => false,
      client: MockClient((_) async => http.Response('[]', 200)),
    );
    await kernel.loadLocal();
  });

  tearDown(() async {
    kernel.dispose();
    settings.dispose();
    await temp.delete(recursive: true);
  });

  test(
    'switch without a TOML preserves existing default Lua scripts',
    () async {
      await write(
        p.join(steam.path, 'config', 'lua', '123.lua'),
        'addappid(123)',
      );
      expect(
        await File(p.join(steam.path, 'opensteamtool.toml')).exists(),
        isFalse,
      );

      await kernel.setInstallMode(KernelInstallMode.dedicatedDirectory);

      final loaded = LuaDirectories(
        steam.path,
        configRoot: dedicated.path,
      ).loadOrder;
      expect(
        loaded.any((root) => File(p.join(root, '123.lua')).existsSync()),
        isTrue,
      );
      expect(
        KernelConfig(dedicated.path).readSync()['diversion']['enabled'],
        isTrue,
      );
    },
  );

  test('switch back preserves the dedicated default Lua directory', () async {
    await kernel.setInstallMode(KernelInstallMode.dedicatedDirectory);
    await KernelConfig(dedicated.path).update('lua', {'paths': <String>[]});
    await write(
      p.join(dedicated.path, 'config', 'lua', '456.lua'),
      'addappid(456)',
    );
    await write(p.join(dedicated.path, 'launch.ini'), 'fixture');

    await kernel.setInstallMode(KernelInstallMode.steamDirectory);

    final loaded = LuaDirectories(steam.path).loadOrder;
    expect(
      loaded.any((root) => File(p.join(root, '456.lua')).existsSync()),
      isTrue,
    );
    expect(
      KernelConfig(steam.path).readSync()['diversion']['enabled'],
      isFalse,
    );
    expect(removedShortcuts, 1);
    expect(await File(p.join(dedicated.path, 'launch.ini')).exists(), isFalse);
  });

  test(
    'cancelled source removal restores both roots and original config',
    () async {
      final core = await write(
        p.join(steam.path, 'OpenSteamTool.dll'),
        'source-core',
      );
      await write(p.join(steam.path, 'xinput1_4.dll'), 'source-side');
      const originalConfig = "# keep comments\n[lua]\npaths = ['custom']\n";
      final config = await write(
        p.join(steam.path, 'opensteamtool.toml'),
        originalConfig,
      );
      await write(
        p.join(steam.path, 'opensteamtool.toml.bak'),
        'source-config-backup',
      );
      final inactiveCore = await write(
        p.join(dedicated.path, 'OpenSteamTool.dll'),
        'inactive-core',
      );
      final inactiveConfig = await write(
        p.join(dedicated.path, 'opensteamtool.toml'),
        '# inactive config\n',
      );

      await expectLater(
        kernel.setInstallMode(
          KernelInstallMode.dedicatedDirectory,
          context: _CancelAfterSourceMoved(core),
        ),
        throwsA(isA<TaskCancelled>()),
      );

      expect(kernel.installMode, KernelInstallMode.steamDirectory);
      expect(await core.exists(), isTrue);
      expect(await core.readAsString(), 'source-core');
      expect(await config.readAsString(), originalConfig);
      expect(
        await File(p.join(steam.path, 'opensteamtool.toml.bak')).readAsString(),
        'source-config-backup',
      );
      expect(await inactiveCore.readAsString(), 'inactive-core');
      expect(await inactiveConfig.readAsString(), '# inactive config\n');
      expect(removedShortcuts, 0);
    },
  );

  test('invalid source config does not alter either installation', () async {
    final core = await write(
      p.join(steam.path, 'OpenSteamTool.dll'),
      'source-core',
    );
    final config = await write(
      p.join(steam.path, 'opensteamtool.toml'),
      '[lua]\npaths = [',
    );
    final inactiveCore = await write(
      p.join(dedicated.path, 'OpenSteamTool.dll'),
      'inactive-core',
    );
    final inactiveConfig = await write(
      p.join(dedicated.path, 'opensteamtool.toml'),
      '# inactive config\n',
    );

    await expectLater(
      kernel.setInstallMode(KernelInstallMode.dedicatedDirectory),
      throwsA(isA<Exception>()),
    );

    expect(kernel.installMode, KernelInstallMode.steamDirectory);
    expect(await core.readAsString(), 'source-core');
    expect(await config.readAsString(), '[lua]\npaths = [');
    expect(await inactiveCore.readAsString(), 'inactive-core');
    expect(await inactiveConfig.readAsString(), '# inactive config\n');
  });

  test(
    'cancelled directory removal restores source data and inactive target',
    () async {
      final core = await write(
        p.join(steam.path, 'OpenSteamTool.dll'),
        'source-core',
      );
      final state = await write(
        p.join(steam.path, 'opensteamtool', 'state.toml'),
        'source-state',
      );
      final save = await write(
        p.join(steam.path, 'cloud_redirect', 'storage', 'save.bin'),
        'source-save',
      );
      final inactiveState = await write(
        p.join(dedicated.path, 'opensteamtool', 'state.toml'),
        'inactive-state',
      );

      await expectLater(
        kernel.setInstallMode(
          KernelInstallMode.dedicatedDirectory,
          context: _CancelAfterSourceMoved(state),
        ),
        throwsA(isA<TaskCancelled>()),
      );

      expect(kernel.installMode, KernelInstallMode.steamDirectory);
      expect(await core.readAsString(), 'source-core');
      expect(await state.readAsString(), 'source-state');
      expect(await save.readAsString(), 'source-save');
      expect(await inactiveState.readAsString(), 'inactive-state');
      expect(
        await File(p.join(dedicated.path, 'opensteamtool.toml')).exists(),
        isFalse,
      );
    },
  );

  test(
    'settings commit failure restores source and inactive installation',
    () async {
      final core = await write(
        p.join(steam.path, 'OpenSteamTool.dll'),
        'source-core',
      );
      final state = await write(
        p.join(steam.path, 'opensteamtool', 'state.toml'),
        'source-state',
      );
      final inactiveCore = await write(
        p.join(dedicated.path, 'OpenSteamTool.dll'),
        'inactive-core',
      );
      final inactiveState = await write(
        p.join(dedicated.path, 'opensteamtool', 'state.toml'),
        'inactive-state',
      );
      settings.failModeChange = true;

      await expectLater(
        kernel.setInstallMode(KernelInstallMode.dedicatedDirectory),
        throwsA(isA<FileSystemException>()),
      );

      expect(kernel.installMode, KernelInstallMode.steamDirectory);
      expect(await core.readAsString(), 'source-core');
      expect(await state.readAsString(), 'source-state');
      expect(await inactiveCore.readAsString(), 'inactive-core');
      expect(await inactiveState.readAsString(), 'inactive-state');
      expect(
        await File(p.join(dedicated.path, 'opensteamtool.toml')).exists(),
        isFalse,
      );
    },
  );
}
