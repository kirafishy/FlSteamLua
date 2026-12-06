import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/kernel/kernel_config.dart';
import 'package:fl_steam_lua/features/kernel/kernel_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import '../support/windows_test_paths.dart';

void main() {
  late Directory temp, steam, dedicated;
  late SettingsStore settings;
  late AppPaths paths;
  late KernelService service;

  KernelService create({KernelFileWriter? writer}) => KernelService(
    paths: paths,
    settings: settings,
    dedicatedRoot: dedicated.path,
    isSteamRunning: () async => false,
    fileWriter: writer,
    client: MockClient((_) async => http.Response('[]', 200)),
  );

  Future<File> write(String path, String value) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    return file.writeAsString(value);
  }

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('kernel-recovery-test-');
    final root = shortPathWhenAvailable(temp.path);
    steam = await Directory(p.join(root, 'Steam')).create();
    dedicated = await Directory(p.join(root, 'dedicated')).create();
    paths = AppPaths(p.join(root, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('steamPath', steam.path);
    await write(p.join(steam.path, 'steam.exe'), 'fixture');
    service = create();
    await service.loadLocal();
  });

  tearDown(() async {
    service.dispose();
    settings.dispose();
    await temp.delete(recursive: true);
  });

  Future<KernelRecoveryBackup> cleanResidual() async {
    await write(p.join(steam.path, 'midimap.dll'), 'original residual');
    final scan = await service.scanResiduals();
    final item = scan.items.singleWhere(
      (item) => item.relativePath == 'midimap.dll',
    );
    final result = await service.executeResidualCleanup(
      service.createResidualCleanupPlan([item.id]),
    );
    expect(result.success, isTrue);
    return (await service.recoveryBackups()).single;
  }

  test(
    'Windows aliases permit backup discovery and recovery',
    () async {
      service.dispose();
      settings.dispose();
      steam = Directory(windowsPathAlias(steam.path));
      dedicated = Directory(windowsPathAlias(dedicated.path));
      paths = AppPaths(windowsPathAlias(paths.root));
      settings = SettingsStore(paths);
      await settings.set('steamPath', steam.path);
      service = create();
      await service.loadLocal();
      final backup = await cleanResidual();

      await service.restoreRecovery(await service.previewRecovery(backup));

      expect(
        await File(p.join(steam.path, 'midimap.dll')).readAsString(),
        'original residual',
      );
    },
    skip: !Platform.isWindows,
  );

  test('a backup directory behind a link is rejected before writes', () async {
    final target = await Directory(p.join(temp.path, 'backup-target')).create();
    final linkedRoot = await Link(
      p.join(temp.path, 'backup-link'),
    ).create(target.path);
    final installationRoot = p.join(
      linkedRoot.path,
      'backups',
      'kernel-install-mode',
    );
    await write(
      p.join(installationRoot, 'old', 'migration.json'),
      jsonEncode({
        'createdAt': DateTime.now().toIso8601String(),
        'targetRoot': steam.path,
        'items': ['midimap.dll'],
      }),
    );
    paths.configureBasePath(linkedRoot.path);
    service.dispose();
    service = create();

    await expectLater(
      service.recoveryBackups(),
      throwsA(isA<FileSystemException>()),
    );
    expect(
      await File(p.join(installationRoot, 'old', 'migration.json')).exists(),
      isTrue,
    );
  });

  test(
    'residual cleanup records recoverable target and supports undo after restarting service',
    () async {
      final backup = await cleanResidual();
      final file = File(p.join(steam.path, 'midimap.dll'));
      expect(await file.exists(), isFalse);
      final manifest =
          jsonDecode(
                await File(p.join(backup.path, 'recovery.json')).readAsString(),
              )
              as Map;
      expect(manifest['targetRoot'], steam.path);
      expect((manifest['items'] as List).single['removed'], isTrue);
      service.dispose();
      service = create();
      await service.loadLocal();
      final loaded = (await service.recoveryBackups()).single;
      await write(file.path, 'new file');
      final preview = await service.previewRecovery(loaded);
      expect(preview.paths, ['midimap.dll']);
      await service.restoreRecovery(preview);
      expect(await file.readAsString(), 'original residual');
      final undo = (await service.recoveryBackups()).singleWhere(
        (backup) => backup.beforeRecovery,
      );
      await service.restoreRecovery(await service.previewRecovery(undo));
      expect(await file.readAsString(), 'new file');
    },
  );

  test(
    'old residual backup requires an explicit target and cancellation does not write',
    () async {
      final root = Directory(p.join(service.backupDirectory, 'residual-old'));
      await write(p.join(root.path, 'midimap.dll'), 'old backup');
      final file = await write(p.join(steam.path, 'midimap.dll'), 'current');
      final backup = (await service.recoveryBackups()).single;
      expect(backup.targetRoot, isNull);
      await expectLater(service.previewRecovery(backup), throwsStateError);
      final preview = await service.previewRecovery(
        backup,
        targetRoot: steam.path,
      );
      expect(await file.readAsString(), 'current');
      final progress = TaskProgress('cancel', 'cancel')
        ..cancellationRequested = true;
      await expectLater(
        service.restoreRecovery(preview, context: TaskContext(progress, () {})),
        throwsA(isA<TaskCancelled>()),
      );
      expect(await file.readAsString(), 'current');
      await service.restoreRecovery(preview);
      expect(await file.readAsString(), 'old backup');
    },
  );

  test(
    'old residual bin file recovery preserves other files in its parent directory',
    () async {
      final root = Directory(
        p.join(service.backupDirectory, 'residual-old-bin'),
      );
      await write(p.join(root.path, 'bin', 'dwmapi.dll'), 'backup loader');
      final client = await write(
        p.join(steam.path, 'bin', 'steamclient.dll'),
        'keep client',
      );
      final backup = (await service.recoveryBackups()).single;
      final preview = await service.previewRecovery(
        backup,
        targetRoot: steam.path,
      );
      expect(preview.paths, [p.join('bin', 'dwmapi.dll')]);
      await service.restoreRecovery(preview);
      expect(await client.readAsString(), 'keep client');
      expect(
        await File(p.join(steam.path, 'bin', 'dwmapi.dll')).readAsString(),
        'backup loader',
      );
    },
  );

  test(
    'target mismatch, changed target and modified backup are rejected before writes',
    () async {
      final backup = await cleanResidual();
      await expectLater(
        service.previewRecovery(backup, targetRoot: dedicated.path),
        throwsStateError,
      );
      final preview = await service.previewRecovery(backup);
      final file = await write(p.join(steam.path, 'midimap.dll'), 'newer');
      await expectLater(service.restoreRecovery(preview), throwsStateError);
      expect(await file.readAsString(), 'newer');
      await write(p.join(backup.path, 'midimap.dll'), 'tampered');
      await expectLater(service.previewRecovery(backup), throwsFormatException);
      expect(await file.readAsString(), 'newer');
    },
  );

  test(
    'failed restore returns the target contents to the pre-restore state',
    () async {
      final backup = await cleanResidual();
      final file = await write(
        p.join(steam.path, 'midimap.dll'),
        'before recovery',
      );
      service.dispose();
      service = create(
        writer: (_, _) async =>
            throw const FileSystemException('injected write failure'),
      );
      await service.loadLocal();
      final preview = await service.previewRecovery(backup);
      await expectLater(
        service.restoreRecovery(preview),
        throwsA(isA<FileSystemException>()),
      );
      expect(await file.readAsString(), 'before recovery');
      expect(
        (await service.recoveryBackups()).where(
          (value) => value.beforeRecovery,
        ),
        hasLength(1),
      );
    },
  );

  test(
    'installation target history restores exact directory contents and supports undo',
    () async {
      await write(p.join(steam.path, 'OpenSteamTool.dll'), 'source core');
      await write(
        p.join(steam.path, 'opensteamtool', 'data.txt'),
        'source data',
      );
      await write(p.join(dedicated.path, 'OpenSteamTool.dll'), 'inactive core');
      await write(
        p.join(dedicated.path, 'opensteamtool', 'data.txt'),
        'inactive data',
      );
      await service.setInstallMode(KernelInstallMode.dedicatedDirectory);
      final backup = (await service.recoveryBackups()).single;
      expect(backup.kind, KernelRecoveryKind.installation);
      final extra = await write(
        p.join(dedicated.path, 'opensteamtool', 'new.txt'),
        'new data',
      );
      final preview = await service.previewRecovery(backup);
      expect(preview.paths, contains(p.join('opensteamtool', 'new.txt')));
      await service.restoreRecovery(preview);
      expect(
        await File(p.join(dedicated.path, 'OpenSteamTool.dll')).readAsString(),
        'inactive core',
      );
      expect(
        await File(
          p.join(dedicated.path, 'opensteamtool', 'data.txt'),
        ).readAsString(),
        'inactive data',
      );
      expect(await extra.exists(), isFalse);
      expect(service.installMode, KernelInstallMode.dedicatedDirectory);
      final undo = (await service.recoveryBackups()).singleWhere(
        (value) => value.beforeRecovery,
      );
      await service.restoreRecovery(await service.previewRecovery(undo));
      expect(await extra.readAsString(), 'new data');
    },
  );

  test('legacy migration manifest rejects paths outside its target', () async {
    final root = paths.directory('backups/kernel-install-mode/old');
    await root.create(recursive: true);
    await write(
      p.join(root.path, 'migration.json'),
      jsonEncode({
        'createdAt': DateTime.now().toIso8601String(),
        'targetRoot': steam.path,
        'items': ['../outside'],
      }),
    );
    final backup = (await service.recoveryBackups()).single;
    await expectLater(service.previewRecovery(backup), throwsFormatException);
  });

  test(
    'a missing file in an old migration backup cannot delete the live target',
    () async {
      final root = paths.directory('backups/kernel-install-mode/missing-file');
      await root.create(recursive: true);
      await write(
        p.join(root.path, 'migration.json'),
        jsonEncode({
          'createdAt': DateTime.now().toIso8601String(),
          'targetRoot': steam.path,
          'items': ['OpenSteamTool.dll'],
        }),
      );
      final target = await write(
        p.join(steam.path, 'OpenSteamTool.dll'),
        'current',
      );
      final backup = (await service.recoveryBackups()).single;
      await expectLater(service.previewRecovery(backup), throwsFormatException);
      expect(await target.readAsString(), 'current');
    },
  );

  test(
    'routine kernel settings do not create or overwrite historical bak files',
    () async {
      final config = KernelConfig(steam.path);
      await config.update('manifest', {'url': '20770407'});
      final oldBackup = File('${config.file.path}.bak');
      expect(await oldBackup.exists(), isFalse);
      await oldBackup.writeAsString('existing backup');
      await config.update('manifest', {'url': 'steamrun'});
      expect(await oldBackup.readAsString(), 'existing backup');
    },
  );
}
