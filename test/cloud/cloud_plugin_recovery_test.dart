import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/kernel/kernel_config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  late AppPaths paths;
  late SettingsStore settings;
  late CloudService service;
  late File dll, metadata, toml;
  const original = [77, 90, 1, 2, 3];
  const current = [77, 90, 5, 6, 7];

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('cloud-plugin-recovery-');
    paths = AppPaths(p.join(temp.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    final root = await Directory(p.join(temp.path, 'Steam')).create();
    await settings.set('steamPath', root.path);
    dll = File(p.join(root.path, 'cloud_redirect.dll'));
    metadata = File(paths.file('data/cloud-redirect-plugin.json'));
    toml = File(p.join(root.path, 'opensteamtool.toml'));
    service = CloudService(
      paths: paths,
      settings: settings,
      configDirectory: p.join(temp.path, 'config'),
      credentialCodec: CredentialCodec(
        protect: Uint8List.fromList,
        unprotect: Uint8List.fromList,
      ),
      processReader: () async => const [],
      client: MockClient((_) async => http.Response('offline', 503)),
    );
    await service.setSyncPath(p.join(temp.path, 'saves'));
    await dll.writeAsBytes(original);
    await metadata.writeAsString(
      jsonEncode({
        'repository': cloudPluginDefaultRepository,
        'tag': 'v2.6.10',
        'sha256': sha256.convert(original).toString(),
        'path': dll.path,
        'installedAt': DateTime(2026).toUtc().toIso8601String(),
      }),
    );
    await KernelConfig(root.path).update('cloud', {'enabled': true});
  });
  tearDown(() async {
    await service.shutdown();
    service.dispose();
    settings.dispose();
    await temp.delete(recursive: true);
  });

  test(
    'uninstalled plugin history restores DLL, provenance and enablement and can undo recovery',
    () async {
      await service.removePlugin();
      expect(await dll.exists(), isFalse);
      final backup = (await service.pluginBackups()).single;
      expect(backup.version, 'v2.6.10');
      final plan = await service.previewPluginRestore(backup);
      expect(await dll.exists(), isFalse, reason: 'Preview never writes');
      await service.runMutation(() => service.restorePluginBackup(plan));
      expect(await dll.readAsBytes(), original);
      expect((await service.installedPluginMetadata())!.tag, 'v2.6.10');
      expect((await service.inspectPlugin()).enabled, isTrue);
      final undo = (await service.pluginBackups()).first;
      expect(undo.size, 0);
      await service.runMutation(
        () async => service.restorePluginBackup(
          await service.previewPluginRestore(undo),
        ),
      );
      expect(await dll.exists(), isFalse);
      expect(await metadata.exists(), isFalse);
    },
  );

  test(
    'legacy DLL needs explicit current-target approval and clears unverifiable provenance',
    () async {
      final legacy = File(paths.file('backups/cloud-dll/old.dll'));
      await legacy.parent.create(recursive: true);
      await legacy.writeAsBytes(current);
      final backup = (await service.pluginBackups()).single;
      final plan = await service.previewPluginRestore(backup);
      await expectLater(
        service.restorePluginBackup(plan),
        throwsFormatException,
      );
      expect(await dll.readAsBytes(), original);
      await service.restorePluginBackup(plan, allowLegacyTarget: true);
      expect(await dll.readAsBytes(), current);
      expect(await metadata.exists(), isFalse);
      expect((await service.inspectPlugin()).enabled, isFalse);
    },
  );

  test(
    'changed target and corrupt backup are rejected before replacing the live DLL',
    () async {
      await service.removePlugin();
      final backup = (await service.pluginBackups()).single;
      await dll.writeAsBytes(current);
      final plan = await service.previewPluginRestore(backup);
      await dll.writeAsBytes([77, 90, 99]);
      await expectLater(
        service.restorePluginBackup(plan),
        throwsFormatException,
      );
      expect(await dll.readAsBytes(), [77, 90, 99]);
      await File(p.join(backup.path, 'plugin.dll')).writeAsBytes([1]);
      await expectLater(
        service.previewPluginRestore(backup),
        throwsFormatException,
      );
      expect(await dll.readAsBytes(), [77, 90, 99]);
    },
  );

  test(
    'cancellation before restore leaves the current plugin and history unchanged',
    () async {
      await service.removePlugin();
      final backup = (await service.pluginBackups()).single;
      await dll.writeAsBytes(current);
      final plan = await service.previewPluginRestore(backup);
      final progress = TaskProgress('cancel', 'restore')
        ..cancellationRequested = true;
      await expectLater(
        service.restorePluginBackup(
          plan,
          context: TaskContext(progress, () {}),
        ),
        throwsA(isA<TaskCancelled>()),
      );
      expect(await dll.readAsBytes(), current);
      expect(await service.pluginBackups(), hasLength(1));
    },
  );

  test(
    'failed settings write rolls the DLL and config files back exactly',
    () async {
      await service.removePlugin();
      final backup = (await service.pluginBackups()).single;
      await dll.writeAsBytes(current);
      final pin = File(
        p.join(settings.steamPath, 'cloud_redirect', 'config.json'),
      );
      await pin.parent.create(recursive: true);
      await pin.writeAsString('{invalid');
      final beforeToml = await toml.readAsBytes();
      final plan = await service.previewPluginRestore(backup);
      await expectLater(
        service.restorePluginBackup(plan),
        throwsFormatException,
      );
      expect(await dll.readAsBytes(), current);
      expect(await toml.readAsBytes(), beforeToml);
      expect(await pin.readAsString(), '{invalid');
      expect(await metadata.exists(), isFalse);
    },
  );

  test(
    'switching storage configurations no longer creates persistent config history',
    () async {
      final first = await service.saveStorage(
        name: 'First',
        kind: 'folder',
        values: {'folder': p.join(temp.path, 'first')},
      );
      await service.activateStorage(first.id);
      expect(
        await Directory(paths.file('backups/cloud-config')).exists(),
        isFalse,
      );
    },
  );

  test(
    'incomplete plugin backup directories do not hide committed history',
    () async {
      await service.removePlugin();
      final unfinished = Directory(
        paths.file('backups/cloud-dll/plugin-interrupted'),
      );
      await unfinished.create();
      await File(
        p.join(unfinished.path, 'plugin.dll'),
      ).writeAsBytes([77, 90, 99]);
      final backups = await service.pluginBackups();
      expect(backups, hasLength(1));
      expect(backups.single.version, 'v2.6.10');
      expect(await unfinished.exists(), isTrue);
    },
  );
}
