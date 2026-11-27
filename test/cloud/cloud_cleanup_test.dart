import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/core/steam_process_actions.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_local_cleanup.dart';
import 'package:fl_steam_lua/features/library/kv1.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  late String steam, kernel, repository, backups;
  late CloudLocalCleanup cleanup;
  var running = false;

  Future<File> write(String path, String text) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    return file.writeAsString(text);
  }

  Future<File> remote(String account, int app, String relative, String text) =>
      write(
        p.join(steam, 'userdata', account, '$app', 'remote', relative),
        text,
      );

  Future<File> cache(String account, int app, Map<String, dynamic> entries) =>
      write(
        p.join(steam, 'userdata', account, '$app', 'remotecache.vdf'),
        Kv1.stringify({'$app': entries}),
      );

  Future<void> lua(int app) => write(
    p.join(kernel, 'config', 'stplug-in', '$app.lua'),
    'addappid($app)\n',
  );

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('fl-cloud-cleanup-');
    steam = p.join(temp.path, 'Steam 中文');
    kernel = p.join(temp.path, 'Separate core');
    repository = p.join(temp.path, 'Repository');
    backups = p.join(temp.path, 'Backups');
    running = false;
    cleanup = CloudLocalCleanup(
      steamPath: steam,
      kernelRoot: kernel,
      backupRoot: backups,
      isSteamRunning: () async => running,
    );
  });

  tearDown(() async => temp.delete(recursive: true));

  test(
    'pollution scan excludes system apps, preserves ambiguous files and isolates accounts',
    () async {
      await lua(440);
      await lua(570);
      await lua(760);
      await remote('123', 440, 'ghost', 'bad');
      await remote('123', 440, '570/other.dat', 'foreign');
      await remote('123', 440, '570_%WinMyDocuments%~a', 'mangled');
      await remote('123', 440, 'unknown.dat', 'keep');
      await remote('123', 440, 'save.dat', 'keep shared name');
      await remote('123', 570, 'save.dat', 'keep same name');
      await remote('456', 440, 'save.dat', 'different account');
      await remote('123', 760, '570/screenshots/image.jpg', 'real screenshot');
      await cache('123', 440, {
        'ghost': {'sha': '0' * 40, 'size': '0', 'syncstate': '2'},
        'missing': {'sha': '0' * 40, 'size': '0', 'syncstate': '2'},
        'save.dat': {'sha': 'a' * 40, 'size': '16', 'syncstate': '1'},
      });
      await cache('123', 570, {
        'save.dat': {'sha': 'b' * 40, 'size': '14', 'syncstate': '1'},
      });
      await cache('456', 440, {
        'save.dat': {'sha': 'c' * 40, 'size': '17', 'syncstate': '1'},
      });
      final result = await cleanup.scanContamination();
      expect(result.items.any((item) => item.appId == 760), isFalse);
      expect(
        result.items.where((item) => item.kind == CloudCleanupKind.ghost),
        hasLength(2),
      );
      expect(result.items.where((item) => item.removable), hasLength(4));
      expect(
        result.items.where(
          (item) => item.kind == CloudCleanupKind.crossAppName,
        ),
        hasLength(2),
      );
      expect(
        result.items.singleWhere((item) => item.accountId == '456').kind,
        CloudCleanupKind.tracked,
      );
      expect(
        result.items
            .singleWhere((item) => item.relativePath == 'unknown.dat')
            .removable,
        isFalse,
      );
    },
  );

  for (final fixture in {
    'metadata-only': '"ChangeNumber"\t\t"1"',
    'syntax-invalid': '"1903340"\n{\n"ChangeNumber" "1"\n',
  }.entries) {
    test(
      '${fixture.key} remotecache is unresolved without blocking healthy games or accounts',
      () async {
        await lua(1903340);
        await lua(440);
        final unresolvedCache = await write(
          p.join(steam, 'userdata', '123', '1903340', 'remotecache.vdf'),
          fixture.value,
        );
        final unresolvedSave = await remote(
          '123',
          1903340,
          '570/slot.sav',
          'keep when the index cannot be read',
        );
        final healthyPollution = await remote(
          '123',
          440,
          '570/other.sav',
          'foreign game file',
        );
        final healthyCache = await cache('123', 440, {'ChangeNumber': '8'});
        final otherAccountSave = await remote(
          '456',
          1903340,
          'slot.sav',
          'valid save in another account',
        );
        final otherAccountCache = await cache('456', 1903340, {
          'slot.sav': {'sha': 'a' * 40, 'size': '29', 'syncstate': '1'},
        });
        final originalBytes = {
          for (final file in [
            unresolvedCache,
            unresolvedSave,
            healthyPollution,
            healthyCache,
            otherAccountSave,
            otherAccountCache,
          ])
            file.path: await file.readAsBytes(),
        };

        final scan = await cleanup.scanContamination();

        expect(scan.unresolved, [p.normalize(unresolvedCache.path)]);
        expect(scan.items.map((item) => item.path).toSet(), {
          p.normalize(healthyPollution.path),
          p.normalize(otherAccountSave.path),
        });
        final removable = scan.items.where((item) => item.removable).toList();
        expect(removable, hasLength(1));
        expect(removable.single.path, p.normalize(healthyPollution.path));
        expect(removable.single.kind, CloudCleanupKind.foreignAppId);
        expect(
          scan.items.singleWhere((item) => item.accountId == '456').kind,
          CloudCleanupKind.tracked,
        );
        for (final original in originalBytes.entries) {
          expect(
            await File(original.key).readAsBytes(),
            original.value,
            reason: 'Scanning must not change ${original.key}',
          );
        }

        await cleanup.clean(scan, {removable.single.id});

        expect(await healthyPollution.exists(), isFalse);
        for (final file in [
          unresolvedCache,
          unresolvedSave,
          otherAccountSave,
          otherAccountCache,
        ]) {
          expect(
            await file.readAsBytes(),
            originalBytes[file.path],
            reason: 'Cleaning a healthy game must preserve ${file.path}',
          );
        }
        expect(Kv1.parse(await healthyCache.readAsString()), {
          '440': {'ChangeNumber': '8'},
        });
      },
    );
  }

  test(
    'selected cleanup verifies backups, repairs only selected remotecache entries and restores conflicts',
    () async {
      await lua(440);
      final bad = await remote('123', 440, 'ghost', 'pollution');
      final keep = await remote('123', 440, 'save.dat', 'legitimate');
      final original = await cache('123', 440, {
        'ghost': {'sha': '0' * 40, 'size': '0', 'syncstate': '2'},
        'missing': {'sha': '0' * 40, 'size': '0', 'syncstate': '2'},
        'save.dat': {'sha': 'a' * 40, 'size': '10', 'syncstate': '1'},
        'ChangeNumber': '8',
      });
      final cacheBytes = await original.readAsBytes();
      final scan = await cleanup.scanContamination();
      final backup = await cleanup.clean(
        scan,
        scan.items
            .where((item) => item.removable)
            .map((item) => item.id)
            .toSet(),
      );
      expect(await bad.exists(), isFalse);
      expect(await keep.readAsString(), 'legitimate');
      final repaired = Kv1.parse(await original.readAsString())['440'] as Map;
      expect(repaired.keys.toSet(), {'save.dat', 'ChangeNumber'});
      expect(repaired['ChangeNumber'], '8');
      expect((await cleanup.backups()).single.files.toSet(), {
        bad.path,
        original.path,
      });
      await bad.writeAsString('new progress');
      final conflict = await cleanup.restore(backup);
      expect(conflict, isNotNull);
      expect(await bad.readAsString(), 'pollution');
      expect(await original.readAsBytes(), cacheBytes);
      final conflictManifest =
          jsonDecode(
                await File(
                  p.join(conflict!.path, 'manifest.json'),
                ).readAsString(),
              )
              as Map;
      final index = (conflictManifest['files'] as List).singleWhere(
        (item) => item['path'] == bad.path,
      )['index'];
      expect(
        await File(p.join(conflict.path, 'files', '$index.bin')).readAsString(),
        'new progress',
      );
      expect(await File(p.join(backup.path, 'manifest.json')).exists(), isTrue);
    },
  );

  test(
    'pollution repair never collects plugin stores or normal game files',
    () async {
      await lua(440);
      final pollution = await remote('123', 440, '570/other.sav', 'foreign');
      final valid = await remote('123', 440, 'slot.sav', 'valid');
      final retained = [
        valid,
        await write(p.join(repository, '123', '440', 'slot'), 'repository'),
        await write(
          p.join(kernel, 'cloud_redirect', 'storage', '123', '440', 'slot'),
          'cache',
        ),
        await write(
          p.join(kernel, 'cloud_redirect', 'blobs', '123', '440', 'blob'),
          'blob',
        ),
        await write(
          p.join(steam, 'userdata', '123', '440', 'localconfig.vdf'),
          'settings',
        ),
        await write(
          p.join(temp.path, 'Documents', 'game', 'slot.sav'),
          'external save',
        ),
        await remote('123', 999, '440/other.sav', 'no Lua game'),
      ];
      final scan = await cleanup.scanContamination();
      expect(scan.items.map((item) => item.path).toSet(), {
        p.normalize(pollution.path),
        p.normalize(valid.path),
      });
      await expectLater(
        cleanup.clean(scan, {
          scan.items.singleWhere((item) => item.path == valid.path).id,
        }),
        throwsFormatException,
      );
      final selected = scan.items
          .where((item) => item.removable)
          .map((item) => item.id)
          .toSet();
      expect(selected, hasLength(1));
      await cleanup.clean(scan, selected);
      expect(await pollution.exists(), isFalse);
      for (final file in retained) {
        expect(await file.exists(), isTrue, reason: file.path);
      }
    },
  );

  test('Steam and same-size source changes reject before deletion', () async {
    await lua(440);
    final source = await remote('123', 440, '570/slot', 'one');
    final preview = await cleanup.scanContamination();
    final selection = preview.items.map((item) => item.id).toSet();
    running = true;
    await expectLater(
      cleanup.clean(preview, selection),
      throwsA(isA<SteamRunningException>()),
    );
    expect(await source.readAsString(), 'one');
    running = false;
    await source.writeAsString('two');
    await expectLater(
      cleanup.clean(preview, selection),
      throwsA(isA<FileSystemException>()),
    );
    expect(await source.readAsString(), 'two');
  });

  test(
    'cancellation after mutation restores deleted sources and keeps verified backup',
    () async {
      await lua(440);
      final source = await remote('123', 440, '570/slot', 'progress');
      final second = await remote('123', 440, '570/slot2', 'more progress');
      final preview = await cleanup.scanContamination();
      final task = TaskProgress('fixture', 'cleanup');
      final context = TaskContext(task, () {
        if (task.progress == 0.5) task.cancellationRequested = true;
      });
      await expectLater(
        cleanup.clean(
          preview,
          preview.items.map((item) => item.id).toSet(),
          context: context,
        ),
        throwsA(isA<TaskCancelled>()),
      );
      expect(await source.readAsString(), 'progress');
      expect(await second.readAsString(), 'more progress');
      expect(await cleanup.backups(), hasLength(1));
      // A request already cancelled at the system boundary never changes files.
      final cancelled = TaskProgress('cancelled', 'cleanup');
      final cancelledContext = TaskContext(cancelled, () {});
      cancelled.cancellationRequested = true;
      await expectLater(
        cleanup.clean(
          preview,
          preview.items.map((item) => item.id).toSet(),
          context: cancelledContext,
        ),
        throwsA(isA<TaskCancelled>()),
      );
      expect(await source.readAsString(), 'progress');
      expect(await cleanup.backups(), hasLength(1));
    },
  );

  test(
    'corrupt backups reject restoration before changing any destination',
    () async {
      await lua(440);
      final source = await remote('123', 440, '570/slot', 'saved');
      final preview = await cleanup.scanContamination();
      final backup = await cleanup.clean(
        preview,
        preview.items.map((item) => item.id).toSet(),
      );
      await source.writeAsString('current');
      await File(
        p.join(backup.path, 'files', '0.bin'),
      ).writeAsString('corrupt');
      await expectLater(
        cleanup.restore(backup),
        throwsA(isA<FileSystemException>()),
      );
      expect(await source.readAsString(), 'current');
    },
  );
}
