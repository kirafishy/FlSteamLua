import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/storage_manager.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('AppPaths relocates every application path under one base', () async {
    final root = await Directory.systemTemp.createTemp('flsteamlua-paths-');
    final base = p.join(root.path, 'custom-data');
    final paths = AppPaths(p.join(root.path, 'app'));
    paths.configureBasePath(base);
    await paths.initialize();
    try {
      expect(
        paths.file('cache/covers/a.jpg'),
        p.join(base, 'cache', 'covers', 'a.jpg'),
      );
      expect(
        paths.file('backups/lua/a.zip'),
        p.join(base, 'backups', 'lua', 'a.zip'),
      );
      expect(
        paths.file('kernel-packages/version.json'),
        p.join(base, 'kernel-packages', 'version.json'),
      );
      expect(
        paths.file('dedicated-steam/steam.exe'),
        p.join(base, 'dedicated-steam', 'steam.exe'),
      );
      expect(paths.file('library.json'), p.join(base, 'library.json'));
      for (final name in appStorageDirectories) {
        expect(paths.storageLocation(name), p.join(base, name));
        expect(await Directory(paths.storageLocation(name)).exists(), isTrue);
      }
      expect(paths.defaultRoot, p.join(root.path, 'app'));
      paths.configureBasePath(null);
      expect(paths.root, paths.defaultRoot);
      expect(
        paths.file('library.json'),
        p.join(paths.defaultRoot, 'library.json'),
      );
      expect(
        () => paths.configureBasePath('relative-folder'),
        throwsArgumentError,
      );
    } finally {
      await root.delete(recursive: true);
    }
  });

  test('settings stay in the fixed bootstrap root after relocation', () async {
    final root = await Directory.systemTemp.createTemp(
      'flsteamlua-settings-base-',
    );
    try {
      final base = p.join(root.path, 'custom-data');
      final paths = AppPaths(p.join(root.path, 'app'));
      final settings = SettingsStore(paths);
      await settings.setStorageBasePath(base);
      paths.configureBasePath(settings.storageBasePath);
      await settings.set('language', 'en');
      final loaded = SettingsStore(AppPaths(p.join(root.path, 'app')));
      await loaded.load();
      expect(loaded.storageBasePath, base);
      expect(loaded.language, 'en');
      expect(
        await File(p.join(paths.defaultRoot, 'settings.json')).exists(),
        isTrue,
      );
      expect(await File(p.join(base, 'settings.json')).exists(), isFalse);
      await settings.setStorageBasePath(paths.defaultRoot);
      await loaded.load();
      expect(loaded.storageBasePath, '');
      loaded.dispose();
      settings.dispose();
    } finally {
      await root.delete(recursive: true);
    }
  });

  test('legacy category overrides are ignored and removed on save', () async {
    final root = await Directory.systemTemp.createTemp(
      'flsteamlua-settings-old-',
    );
    try {
      final paths = AppPaths(p.join(root.path, 'app'));
      await Directory(paths.defaultRoot).create();
      final file = File(p.join(paths.defaultRoot, 'settings.json'));
      await file.writeAsString(
        jsonEncode({
          'storageLocations': {'cache': p.join(root.path, 'old-cache')},
          'language': 'en',
        }),
      );
      final settings = SettingsStore(paths);
      await settings.load();
      expect(settings.storageBasePath, '');
      expect(
        paths.storageLocation('cache'),
        p.join(paths.defaultRoot, 'cache'),
      );
      await settings.set('theme', 'dark');
      final saved = jsonDecode(await file.readAsString()) as Map;
      expect(saved.containsKey('storageLocations'), isFalse);
      expect(saved['language'], 'en');
      expect(
        () => settings.setStorageBasePath('relative'),
        throwsArgumentError,
      );
      settings.dispose();
    } finally {
      await root.delete(recursive: true);
    }
  });

  test('storage directories can be measured, moved and cleared', () async {
    final root = await Directory.systemTemp.createTemp('flsteamlua-storage-');
    final source = Directory(p.join(root.path, 'source'));
    final destination = Directory(p.join(root.path, 'destination'));
    try {
      await Directory(p.join(source.path, 'nested')).create(recursive: true);
      await File(
        p.join(source.path, 'nested', 'data.bin'),
      ).writeAsBytes([1, 2, 3]);
      await destination.create();

      final before = await measureStorageDirectory(source.path);
      expect(before.bytes, 3);
      expect(before.files, 1);

      await moveStorageDirectory(source.path, destination.path);
      expect(await source.exists(), isFalse);
      expect(
        await File(
          p.join(destination.path, 'nested', 'data.bin'),
        ).readAsBytes(),
        [1, 2, 3],
      );

      await clearStorageDirectory(destination.path);
      expect(await destination.exists(), isTrue);
      expect(await destination.list().isEmpty, isTrue);
      expect(formatStorageBytes(1536), '1.50 KB');
    } finally {
      await root.delete(recursive: true);
    }
  });

  for (final sourceExists in [true, false]) {
    test(
      'an ${sourceExists ? 'empty' : 'absent'} source cannot adopt user documents as storage',
      () async {
        final root = await Directory.systemTemp.createTemp(
          'flsteamlua-storage-target-',
        );
        addTearDown(() => root.delete(recursive: true));
        final source = Directory(p.join(root.path, 'cache'));
        if (sourceExists) await source.create();
        final document = File(p.join(root.path, 'documents', 'report.txt'));
        await document.parent.create();
        await document.writeAsString('user data');

        await expectLater(
          moveStorageDirectory(source.path, document.parent.path),
          throwsA(
            isA<StorageMoveException>().having(
              (error) => error.failure,
              'failure',
              StorageMoveFailure.nonemptyFolder,
            ),
          ),
        );

        expect(await document.readAsString(), 'user data');
        expect(await source.exists(), sourceExists);
      },
    );
  }

  test('an empty cache can move to an empty destination', () async {
    final root = await Directory.systemTemp.createTemp(
      'flsteamlua-empty-storage-',
    );
    addTearDown(() => root.delete(recursive: true));
    final source = await Directory(p.join(root.path, 'cache')).create();
    final destination = await Directory(
      p.join(root.path, 'new-cache'),
    ).create();

    await moveStorageDirectory(source.path, destination.path);

    expect(await source.exists(), isFalse);
    expect(await destination.exists(), isTrue);
    expect(await destination.list().isEmpty, isTrue);
  });

  test(
    'cancelled copies retain their source and remove only new targets',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'flsteamlua-copy-cancel-',
      );
      addTearDown(() => root.delete(recursive: true));
      final source = await Directory(p.join(root.path, 'source')).create();
      final original = File(p.join(source.path, 'data.bin'));
      await original.writeAsBytes(List.filled(2 * 1024 * 1024, 7));
      final destination = p.join(root.path, 'target');
      final progress = TaskProgress('cancel-copy', 'copy');
      final task = TaskContext(progress, () {});

      await expectLater(
        moveStorageDirectory(
          source.path,
          destination,
          task: task,
          onProgress: (value) {
            if (value.bytes > 0) progress.cancellationRequested = true;
          },
        ),
        throwsA(isA<TaskCancelled>()),
      );

      expect(await original.length(), 2 * 1024 * 1024);
      expect(await Directory(destination).exists(), isFalse);
    },
  );

  test(
    'source deletion starts only after commit and progress uses real bytes',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'flsteamlua-copy-commit-',
      );
      addTearDown(() => root.delete(recursive: true));
      final source = await Directory(p.join(root.path, 'source')).create();
      final original = File(p.join(source.path, 'data.bin'));
      await original.writeAsBytes([1, 2, 3]);
      final destination = p.join(root.path, 'target');
      final progress = <StorageMoveProgress>[];
      await moveStorageDirectory(
        source.path,
        destination,
        onProgress: progress.add,
        commit: () async {
          expect(await original.readAsBytes(), [1, 2, 3]);
          expect(await File(p.join(destination, 'data.bin')).readAsBytes(), [
            1,
            2,
            3,
          ]);
        },
      );
      expect(await source.exists(), isFalse);
      expect(progress.last.bytes, 3);
      expect(progress.last.totalBytes, 3);
      expect(progress.last.files, 1);
      expect(progress.last.totalFiles, 1);
      expect(progress.last.fraction, 1);
      expect(
        StorageMoveProgress(
          relativePath: '',
          bytes: 0,
          totalBytes: 0,
          files: 1,
          totalFiles: 2,
        ).fraction,
        .5,
      );
    },
  );

  test(
    'failed copy cleanup preserves unrelated files created in the target',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'flsteamlua-copy-owned-',
      );
      addTearDown(() => root.delete(recursive: true));
      final source = await Directory(p.join(root.path, 'source')).create();
      final original = File(p.join(source.path, 'data.bin'));
      await original.writeAsBytes([1, 2, 3]);
      final destination = p.join(root.path, 'target');
      final document = File(p.join(destination, 'user.txt'));
      final failure = StateError('Copy interrupted');
      await expectLater(
        moveStorageDirectory(
          source.path,
          destination,
          onProgress: (progress) {
            if (progress.bytes == 0) return;
            document.writeAsStringSync('keep');
            throw failure;
          },
        ),
        throwsA(same(failure)),
      );
      expect(await original.readAsBytes(), [1, 2, 3]);
      expect(await document.readAsString(), 'keep');
      expect(await File(p.join(destination, 'data.bin')).exists(), isFalse);
    },
  );

  test(
    'source cleanup failure keeps the committed destination and reports it',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'flsteamlua-copy-cleanup-',
      );
      addTearDown(() => root.delete(recursive: true));
      final source = await Directory(p.join(root.path, 'source')).create();
      await File(p.join(source.path, 'data.bin')).writeAsBytes([3, 4]);
      final destination = p.join(root.path, 'target');
      await expectLater(
        moveStorageDirectory(
          source.path,
          destination,
          commit: () async {
            await source.rename(p.join(root.path, 'externally-moved-source'));
          },
        ),
        throwsA(
          isA<StorageMoveCommittedException>().having(
            (error) => error.cause,
            'cause',
            isA<FileSystemException>(),
          ),
        ),
      );
      expect(await File(p.join(destination, 'data.bin')).readAsBytes(), [3, 4]);
    },
  );
}
