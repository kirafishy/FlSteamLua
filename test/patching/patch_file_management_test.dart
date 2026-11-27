import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/patching/patching_service.dart';
import 'package:fl_steam_lua/features/patching/v38_config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  late Directory game;
  late AppPaths paths;
  late SettingsStore settings;
  late PatchingService service;
  late PatchTarget target;
  Future<void> write(String name, String text) async {
    final file = File(p.join(game.path, name));
    await file.parent.create(recursive: true);
    await file.writeAsString(text);
  }

  Future<String> read(String name) =>
      File(p.join(game.path, name)).readAsString();
  Future<PatchInstallPlan> prepare(
    Map<String, String> files, {
    String id = 'a',
  }) => service.prepareFiles(
    target,
    {
      for (final entry in files.entries)
        entry.key: Uint8List.fromList(utf8.encode(entry.value)),
    },
    downloadId: id,
    kind: 'test',
  );

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('patch-file-management-');
    game = await Directory(p.join(temp.path, 'game')).create();
    paths = AppPaths(p.join(temp.path, 'data'));
    settings = SettingsStore(paths);
    service = PatchingService(paths: paths, settings: settings);
    target = PatchTarget(appId: 123, directory: game.path, gameVersion: '100');
  });
  tearDown(() async {
    settings.dispose();
    await temp.delete(recursive: true);
  });

  test(
    'same package repairs known originals and missing files after validation',
    () async {
      await write('game.exe', 'original');
      final files = {'game.exe': 'patch', 'api.dll': 'library'};
      await service.executeInstall(await prepare(files));
      await write('game.exe', 'original');
      await File(p.join(game.path, 'api.dll')).delete();
      final plan = await prepare(files);
      expect(plan.isNoOp, isFalse);
      await service.executeInstall(plan);
      expect(await read('game.exe'), 'patch');
      expect(await read('api.dll'), 'library');
      expect((await prepare(files)).isNoOp, isTrue);
    },
  );

  test(
    'EXE preservation persists for the same package and remains reapplicable',
    () async {
      await write('launcher.exe', 'original launcher');
      final files = {
        'launcher.exe': 'notice',
        'bin/game.exe': 'game',
        'api.dll': 'api',
      };
      final preview = await prepare(files);
      expect(
        preview.executableFiles.map((e) => e.path),
        unorderedEquals(['launcher.exe', p.join('bin', 'game.exe')]),
      );
      final launcher = preview.executableFiles.firstWhere(
        (e) => e.path == 'launcher.exe',
      );
      expect(launcher.currentSize, 'original launcher'.length);
      expect(launcher.patchSize, 'notice'.length);
      final selected = await service.selectExecutables(preview, {
        'launcher.exe',
      });
      final installed = await service.executeInstall(selected);
      expect(await read('launcher.exe'), 'original launcher');
      expect(await read('api.dll'), 'api');
      service = PatchingService(paths: paths, settings: settings);
      final repeated = await prepare(files);
      expect(
        repeated.executableFiles
            .firstWhere((e) => e.path == 'launcher.exe')
            .preserved,
        isTrue,
      );
      expect(repeated.isNoOp, isTrue);
      await service.executeInstall(repeated);
      final inspected = await service.inspectFiles(
        target,
        installed.installation.id,
      );
      final item = inspected.files.firstWhere((e) => e.path == 'launcher.exe');
      expect(item.state, PatchManagedFileState.preserved);
      expect(item.canReapply, isTrue);
      await service.executeFileChange(
        await service.prepareFileChange(inspected, {
          'launcher.exe',
        }, PatchFileAction.reapply),
      );
      expect(await read('launcher.exe'), 'notice');
      expect(
        (await prepare(files)).executableFiles
            .firstWhere((e) => e.path == 'launcher.exe')
            .preserved,
        isFalse,
      );
    },
  );

  test(
    'preservation choice does not carry to a different package digest',
    () async {
      await write('launcher.exe', 'original');
      await service.executeInstall(
        await service.selectExecutables(await prepare({'launcher.exe': 'v1'}), {
          'launcher.exe',
        }),
      );
      final changed = await prepare({'launcher.exe': 'v2'});
      expect(changed.executableFiles.single.preserved, isFalse);
      await service.executeInstall(changed);
      expect(await read('launcher.exe'), 'v2');
    },
  );

  test(
    'restoring replacements and additions keeps snapshots for reapplication',
    () async {
      await write('game.exe', 'original');
      final files = {'game.exe': 'patch', 'new.dll': 'added'};
      final installed = await service.executeInstall(await prepare(files));
      final initial = await service.inspectFiles(
        target,
        installed.installation.id,
      );
      expect(
        initial.files.every((e) => e.state == PatchManagedFileState.patched),
        isTrue,
      );
      await service.executeFileChange(
        await service.prepareFileChange(
          initial,
          files.keys.toSet(),
          PatchFileAction.restore,
        ),
      );
      expect(await read('game.exe'), 'original');
      expect(await File(p.join(game.path, 'new.dll')).exists(), isFalse);
      final restored = await service.inspectFiles(
        target,
        installed.installation.id,
      );
      expect(
        restored.files.every(
          (e) => e.state == PatchManagedFileState.preserved && e.canReapply,
        ),
        isTrue,
      );
      expect((await prepare(files)).isNoOp, isTrue);
      await service.executeFileChange(
        await service.prepareFileChange(
          restored,
          files.keys.toSet(),
          PatchFileAction.reapply,
        ),
      );
      expect(await read('game.exe'), 'patch');
      expect(await read('new.dll'), 'added');
      final finalState = await service.inspectFiles(
        target,
        installed.installation.id,
      );
      expect(
        finalState.files.every((e) => e.state == PatchManagedFileState.patched),
        isTrue,
      );
      final manifest =
          jsonDecode(await read(managedPatchManifestFileName)) as Map;
      expect((manifest['installations'] as List).single['preserved'], isEmpty);
    },
  );

  test(
    'actual inspection distinguishes original missing and external edits',
    () async {
      await write('game.exe', 'original');
      final files = {
        'game.exe': 'patch',
        'new.dll': 'added',
        'config.ini': 'default',
      };
      final installed = await service.executeInstall(await prepare(files));
      await write('game.exe', 'original');
      await File(p.join(game.path, 'new.dll')).delete();
      await write('config.ini', 'user configuration');
      final state = await service.inspectFiles(
        target,
        installed.installation.id,
      );
      expect(
        {for (final e in state.files) e.path: e.state},
        {
          'game.exe': PatchManagedFileState.original,
          'new.dll': PatchManagedFileState.missing,
          'config.ini': PatchManagedFileState.modified,
        },
      );
      final plan = await prepare(files);
      expect(plan.preview.preservedFiles, ['config.ini']);
      await service.executeInstall(plan);
      expect(await read('config.ini'), 'user configuration');
      expect(await read('game.exe'), 'patch');
      expect(await read('new.dll'), 'added');
    },
  );

  test(
    'selection and file actions reject changes after their previews',
    () async {
      await write('game.exe', 'original');
      final preview = await prepare({'game.exe': 'patch'});
      await write('game.exe', 'new original');
      await expectLater(
        service.selectExecutables(preview, {'game.exe'}),
        throwsA(isA<PatchPlanChangedException>()),
      );
      final installed = await service.executeInstall(
        await prepare({'game.exe': 'patch'}),
      );
      final snapshot = await service.inspectFiles(
        target,
        installed.installation.id,
      );
      final restore = await service.prepareFileChange(snapshot, {
        'game.exe',
      }, PatchFileAction.restore);
      await write('game.exe', 'external');
      await expectLater(
        service.executeFileChange(restore),
        throwsA(isA<PatchPlanChangedException>()),
      );
      expect(await read('game.exe'), 'external');
      await expectLater(
        service.prepareFileChange(snapshot, {
          'game.exe',
        }, PatchFileAction.restore),
        throwsA(isA<PatchPlanChangedException>()),
      );
    },
  );

  test(
    'failed file restore rolls back contents and preservation metadata',
    () async {
      await write('a.exe', 'original-a');
      await write('b.exe', 'original-b');
      final installed = await service.executeInstall(
        await prepare({'a.exe': 'a', 'b.exe': 'b'}),
      );
      final originalManifest = await read(managedPatchManifestFileName);
      final snapshot = await service.inspectFiles(
        target,
        installed.installation.id,
      );
      final plan = await service.prepareFileChange(snapshot, {
        'a.exe',
        'b.exe',
      }, PatchFileAction.restore);
      var writes = 0;
      final failing = PatchingService(
        paths: paths,
        settings: settings,
        fileWriter: (file, data) async {
          if (++writes == 2) {
            throw const FileSystemException('fixture write failure');
          }
          await file.writeAsBytes(data);
        },
      );
      await expectLater(
        failing.executeFileChange(plan),
        throwsA(isA<FileSystemException>()),
      );
      expect(await read('a.exe'), 'a');
      expect(await read('b.exe'), 'b');
      expect(await read(managedPatchManifestFileName), originalManifest);
    },
  );

  test(
    'top layer restores lower layer and lower file actions stay unavailable',
    () async {
      await write('api.dll', 'original');
      final lower = await service.executeInstall(
        await prepare({'api.dll': 'lower'}),
      );
      final upper = await service.executeInstall(
        await prepare({'api.dll': 'upper'}, id: 'b'),
      );
      final lowerState = await service.inspectFiles(
        target,
        lower.installation.id,
      );
      expect(lowerState.files.single.state, PatchManagedFileState.overridden);
      expect(lowerState.files.single.canRestore, isFalse);
      expect(lowerState.files.single.canReapply, isFalse);
      await expectLater(
        service.prepareFileChange(lowerState, {
          'api.dll',
        }, PatchFileAction.restore),
        throwsStateError,
      );
      await service.executeFileChange(
        await service.prepareFileChange(
          await service.inspectFiles(target, upper.installation.id),
          {'api.dll'},
          PatchFileAction.restore,
        ),
      );
      expect(await read('api.dll'), 'lower');
      await service.executeUninstall(
        await service.prepareUninstall(target, upper.installation.id),
      );
      expect(await read('api.dll'), 'lower');
      await service.executeUninstall(
        await service.prepareUninstall(target, lower.installation.id),
      );
      expect(await read('api.dll'), 'original');
    },
  );

  test('same package repair retains personalized V38 snapshot', () async {
    final user = p.join('steam_settings', 'configs.user.ini');
    final raw = {
      user: '[user::general]\naccount_name=Default\n',
      'game.exe': 'patch',
    };
    await write('game.exe', 'original');
    final plan = await service.prepareFiles(
      target,
      {
        for (final entry in raw.entries)
          entry.key: Uint8List.fromList(utf8.encode(entry.value)),
      },
      downloadId: 'v38',
      kind: 'v38',
    );
    await service.executeInstall(
      plan,
      v38Identity: const V38SteamIdentity(
        name: 'Personal',
        steamId: '76561198000000123',
      ),
    );
    final personal = await read(user);
    await write('game.exe', 'original');
    final repeated = await service.prepareFiles(
      target,
      {
        for (final entry in raw.entries)
          entry.key: Uint8List.fromList(utf8.encode(entry.value)),
      },
      downloadId: 'v38',
      kind: 'v38',
    );
    await service.executeInstall(repeated);
    expect(await read(user), personal);
    expect(await read('game.exe'), 'patch');
  });

  test(
    'restored upper layer can reapply after lower layer uninstall',
    () async {
      await write('api.dll', 'original');
      final lower = await service.executeInstall(
        await prepare({'api.dll': 'lower'}),
      );
      final upper = await service.executeInstall(
        await prepare({'api.dll': 'upper'}, id: 'b'),
      );
      await service.executeFileChange(
        await service.prepareFileChange(
          await service.inspectFiles(target, upper.installation.id),
          {'api.dll'},
          PatchFileAction.restore,
        ),
      );
      await service.executeUninstall(
        await service.prepareUninstall(target, lower.installation.id),
      );
      expect(await read('api.dll'), 'original');
      await service.executeFileChange(
        await service.prepareFileChange(
          await service.inspectFiles(target, upper.installation.id),
          {'api.dll'},
          PatchFileAction.reapply,
        ),
      );
      expect(await read('api.dll'), 'upper');
      await service.executeUninstall(
        await service.prepareUninstall(target, upper.installation.id),
      );
      expect(await read('api.dll'), 'original');
    },
  );

  test(
    'uninstalling only a preserved file leaves original and releases tracking',
    () async {
      await write('game.exe', 'original');
      final installed = await service.executeInstall(
        await service.selectExecutables(await prepare({'game.exe': 'patch'}), {
          'game.exe',
        }),
      );
      await service.executeUninstall(
        await service.prepareUninstall(target, installed.installation.id),
      );
      expect(await read('game.exe'), 'original');
      expect(
        await File(p.join(game.path, managedPatchManifestFileName)).exists(),
        isFalse,
      );
    },
  );

  test('file action rejects installation changes since inspection', () async {
    final installed = await service.executeInstall(
      await prepare({'a.exe': 'patch'}),
    );
    final snapshot = await service.inspectFiles(
      target,
      installed.installation.id,
    );
    await service.executeInstall(await prepare({'b.dll': 'other'}, id: 'b'));
    await expectLater(
      service.prepareFileChange(snapshot, {'a.exe'}, PatchFileAction.restore),
      throwsA(isA<PatchPlanChangedException>()),
    );
  });

  test(
    'updating lower layer under a restored upper layer still restores original on uninstall',
    () async {
      await write('api.dll', 'original');
      final lower = await service.executeInstall(
        await prepare({'api.dll': 'lower-v1'}),
      );
      final upper = await service.executeInstall(
        await prepare({'api.dll': 'upper'}, id: 'b'),
      );
      await service.executeFileChange(
        await service.prepareFileChange(
          await service.inspectFiles(target, upper.installation.id),
          {'api.dll'},
          PatchFileAction.restore,
        ),
      );
      expect(await read('api.dll'), 'lower-v1');
      final update = await service.executeInstall(
        await prepare({'api.dll': 'lower-v2'}),
      );
      expect(update.writtenFiles, 1);
      expect(await read('api.dll'), 'lower-v2');
      final uninstallUpper = await service.prepareUninstall(
        target,
        upper.installation.id,
      );
      expect(uninstallUpper.preservedFiles, isEmpty);
      await service.executeUninstall(uninstallUpper);
      expect(await read('api.dll'), 'lower-v2');
      final uninstallLower = await service.prepareUninstall(
        target,
        lower.installation.id,
      );
      expect(uninstallLower.preservedFiles, isEmpty);
      expect(uninstallLower.restoredFiles, ['api.dll']);
      await service.executeUninstall(uninstallLower);
      expect(await read('api.dll'), 'original');
      expect(
        await File(p.join(game.path, managedPatchManifestFileName)).exists(),
        isFalse,
      );
    },
  );

  for (final archive in [false, true]) {
    test(
      '${archive ? 'archive' : 'files'} identity update reports actual writes after no-op preview',
      () async {
        final user = p.join('steam_settings', 'configs.user.ini');
        final content = {
          user: '[user::general]\naccount_name=Default\n',
          'game.exe': 'patch',
        };
        final source = Archive();
        for (final entry in content.entries) {
          source.addFile(
            ArchiveFile.string(entry.key.replaceAll('\\', '/'), entry.value),
          );
        }
        final zip = await File(
          p.join(temp.path, 'patch.zip'),
        ).writeAsBytes(ZipEncoder().encode(source));
        final digest = sha256.convert(await zip.readAsBytes()).toString();
        Future<PatchInstallPlan> prepareIdentity() => archive
            ? service.prepareArchive(
                target,
                zip.path,
                downloadId: 'v38',
                archiveSha256: digest,
                kind: 'v38',
              )
            : service.prepareFiles(
                target,
                {
                  for (final entry in content.entries)
                    entry.key: Uint8List.fromList(utf8.encode(entry.value)),
                },
                downloadId: 'v38',
                kind: 'v38',
              );
        final initial = await service.executeInstall(await prepareIdentity());
        expect(initial.writtenFiles, 2);
        final noOp = await prepareIdentity();
        expect(noOp.isNoOp, isTrue);
        expect(noOp.preview.fileCount, 0);
        const identity = V38SteamIdentity(
          name: 'Personal',
          steamId: '76561198000000123',
        );
        final updated = await service.executeInstall(
          noOp,
          v38Identity: identity,
        );
        expect(updated.writtenFiles, 1);
        expect(updated.isNoOp, isFalse);
        final personal = await read(user);
        expect(personal, contains('account_name=Personal'));
        final repeated = await service.executeInstall(
          await prepareIdentity(),
          v38Identity: identity,
        );
        expect(repeated.writtenFiles, 0);
        expect(repeated.isNoOp, isTrue);
        await File(p.join(game.path, 'game.exe')).delete();
        final repaired = await service.executeInstall(await prepareIdentity());
        expect(repaired.writtenFiles, 1);
        expect(await read(user), personal);
        expect(await read('game.exe'), 'patch');
      },
    );
  }

  test(
    'never-applied preserved EXEs do not alter lower layer or later external files on uninstall',
    () async {
      await write('game.exe', 'original');
      final lower = await service.executeInstall(
        await prepare({'game.exe': 'lower'}),
      );
      final selected = await service.selectExecutables(
        await prepare({'game.exe': 'upper', 'new.exe': 'new'}, id: 'b'),
        {'game.exe', 'new.exe'},
      );
      final upper = await service.executeInstall(selected);
      expect(upper.writtenFiles, 0);
      expect(await read('game.exe'), 'lower');
      expect(await File(p.join(game.path, 'new.exe')).exists(), isFalse);
      await write('new.exe', 'external');
      final uninstall = await service.prepareUninstall(
        target,
        upper.installation.id,
      );
      expect(uninstall.restoredFiles, isEmpty);
      expect(uninstall.removedFiles, isEmpty);
      expect(uninstall.reappliedFiles, isEmpty);
      await service.executeUninstall(uninstall);
      expect(await read('game.exe'), 'lower');
      expect(await read('new.exe'), 'external');
      await service.executeUninstall(
        await service.prepareUninstall(target, lower.installation.id),
      );
      expect(await read('game.exe'), 'original');
    },
  );
}
