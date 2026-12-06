import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/features/kernel/kernel_install_paths.dart';
import 'package:fl_steam_lua/platform/windows/dedicated_steam_launcher.dart';
import 'package:fl_steam_lua/platform/windows/dedicated_steam_shortcut.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('dedicated kernel root uses the local application data directory', () {
    final localAppData = Platform.environment['LOCALAPPDATA'];
    if (localAppData == null || localAppData.isEmpty) return;
    expect(
      defaultDedicatedKernelRoot(),
      p.normalize(p.join(localAppData, 'FlSteamLua', 'ost')),
    );
  });

  test('writes launch configuration and invokes the bundled helper', () async {
    final root = await Directory.systemTemp.createTemp('fl-dedicated-launch-');
    addTearDown(() => root.delete(recursive: true));
    final app = Directory(p.join(root.path, 'app'))
      ..createSync(recursive: true);
    final steam = Directory(p.join(root.path, 'Steam'))
      ..createSync(recursive: true);
    final kernel = Directory(p.join(root.path, 'FlSteamLua'))
      ..createSync(recursive: true);
    File(p.join(steam.path, 'steam.exe')).writeAsStringSync('fixture');
    File(p.join(kernel.path, 'OpenSteamTool.dll')).writeAsStringSync('kernel');
    final helper = File(p.join(app.path, 'dedicated_steam_launcher.exe'))
      ..writeAsStringSync('fixture');
    final calls = <(String, List<String>)>[];
    final launcher = DedicatedSteamLauncher(
      executable: p.join(app.path, 'fl_steam_lua.exe'),
      runner: (executable, arguments) async {
        calls.add((executable, arguments));
        return ProcessResult(1, 0, '', '');
      },
    );

    await launcher.launch(steamRoot: steam.path, kernelRoot: kernel.path);
    await launcher.launch(steamRoot: steam.path, kernelRoot: kernel.path);

    expect(calls, hasLength(2));
    expect(calls.every((call) => call.$1 == helper.path), isTrue);
    expect(
      calls.every(
        (call) =>
            call.$2.length == 2 &&
            call.$2.first == '--kernel-root' &&
            call.$2.last == kernel.path,
      ),
      isTrue,
    );
    final config = File(p.join(kernel.path, 'launch.ini')).readAsStringSync();
    expect(config, contains('SteamRoot=${steam.path}'));
    expect(config, contains('KernelRoot=${kernel.path}'));
  });

  test('dedicated kernel follows the current base path', () {
    final paths = AppPaths(p.join(Directory.systemTemp.path, 'default-data'));
    paths.configureBasePath(p.join(Directory.systemTemp.path, 'moved-data'));
    expect(defaultDedicatedKernelRoot(paths), paths.file('ost'));
  });

  test('shortcut targets the dedicated helper and carries its root', () async {
    final root = await Directory.systemTemp.createTemp('fl-dedicated-link-');
    addTearDown(() => root.delete(recursive: true));
    final app = Directory(p.join(root.path, 'app'))
      ..createSync(recursive: true);
    final kernel = Directory(p.join(root.path, 'FlSteamLua'))
      ..createSync(recursive: true);
    final helper = File(p.join(app.path, 'dedicated_steam_launcher.exe'))
      ..writeAsStringSync('fixture');
    Map<String, String>? environment;
    List<String>? arguments;
    final shortcut = DedicatedSteamShortcut(
      runner: (executable, args, env) async {
        arguments = args;
        environment = env;
        return ProcessResult(
          1,
          0,
          p.join(root.path, 'Desktop', 'FlSteamLua Steam.lnk'),
          '',
        );
      },
    );

    final path = await shortcut.create(
      appExecutable: p.join(app.path, 'fl_steam_lua.exe'),
      kernelRoot: kernel.path,
    );

    expect(path, endsWith('FlSteamLua Steam.lnk'));
    expect(arguments, contains('-Command'));
    expect(environment?['FLSTEAM_LAUNCHER_TARGET'], helper.path);
    expect(environment?['FLSTEAM_LAUNCHER_ROOT'], kernel.path);
  });

  for (final exists in [false, true]) {
    test(
      'refresh only updates an ${exists ? 'existing' : 'absent'} dedicated shortcut',
      () async {
        final root = await Directory.systemTemp.createTemp(
          'fl-dedicated-refresh-',
        );
        addTearDown(() => root.delete(recursive: true));
        final app = Directory(p.join(root.path, 'app'))..createSync();
        File(
          p.join(app.path, 'dedicated_steam_launcher.exe'),
        ).writeAsStringSync('fixture');
        final calls = <(List<String>, Map<String, String>)>[];
        final shortcut = DedicatedSteamShortcut(
          runner: (_, arguments, environment) async {
            calls.add((arguments, environment));
            return ProcessResult(
              1,
              0,
              calls.length == 1 ? (exists ? 'exists' : '') : 'fixture.lnk',
              '',
            );
          },
        );
        await shortcut.refreshIfExists(
          appExecutable: p.join(app.path, 'fl_steam_lua.exe'),
          kernelRoot: p.join(root.path, 'moved', 'ost'),
        );
        expect(calls, hasLength(exists ? 2 : 1));
        if (exists) {
          expect(
            calls.last.$1.last,
            contains(r"$shortcut.Arguments = '--kernel-root"),
          );
          expect(
            calls.last.$2['FLSTEAM_LAUNCHER_ROOT'],
            p.join(root.path, 'moved', 'ost'),
          );
        }
      },
    );
  }

  test(
    'removes only the dedicated shortcut and permits repeated removal',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'fl-dedicated-remove-',
      );
      addTearDown(() => root.delete(recursive: true));
      final desktop = Directory(p.join(root.path, 'Desktop'))..createSync();
      final link = File(p.join(desktop.path, 'FlSteamLua Steam.lnk'));
      final other = File(p.join(desktop.path, 'Steam.lnk'))
        ..writeAsStringSync('unrelated shortcut');
      final shortcut = DedicatedSteamShortcut(
        runner: (executable, arguments, environment) => Process.run(
          executable,
          [
            for (final argument in arguments)
              argument.replaceAll(
                "[Environment]::GetFolderPath('Desktop')",
                r'$env:FLSTEAM_TEST_DESKTOP',
              ),
          ],
          environment: {
            ...Platform.environment,
            ...environment,
            'FLSTEAM_TEST_DESKTOP': desktop.path,
          },
        ),
      );

      await shortcut.remove();
      await link.writeAsString('dedicated shortcut');
      await shortcut.remove();
      await shortcut.remove();

      expect(await link.exists(), isFalse);
      expect(await other.readAsString(), 'unrelated shortcut');
    },
  );
}
