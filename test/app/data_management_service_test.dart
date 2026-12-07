import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/app/data_management_service.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/resource_coordinator.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory directory;
  late AppPaths paths;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('storage-operations-');
    paths = AppPaths(p.join(directory.path, 'app'));
    await paths.initialize();
  });

  tearDown(() => directory.delete(recursive: true));

  DataManagementService service({
    Future<void> Function(String path)? setStorageBasePath,
    Future<void> Function()? clearLanCache,
    void Function()? clearMemoryCache,
    void Function()? clearImageCache,
    Future<void> Function()? beforeMove,
    Future<void> Function()? afterMove,
  }) => DataManagementService(
    paths: paths,
    setStorageBasePath:
        setStorageBasePath ?? (path) async => paths.configureBasePath(path),
    lanCacheStats: () async => (bytes: 0, files: 0),
    clearLanCache: clearLanCache ?? () async {},
    clearMemoryCache: clearMemoryCache ?? () {},
    clearImageCache: clearImageCache ?? () {},
    beforeMove: beforeMove,
    afterMove: afterMove,
  );

  test(
    'moving the base copies all application data before committing its path',
    () async {
      final original = File(paths.file(p.join('cache', 'nested', 'data.bin')));
      await original.parent.create(recursive: true);
      await original.writeAsBytes([1, 2, 3]);
      final rootData = File(paths.file('library.json'));
      await rootData.writeAsString('library');
      final kernel = File(paths.file('kernel-packages/version/current.dll'));
      await kernel.parent.create(recursive: true);
      await kernel.writeAsString('kernel');
      final bootstrap = File(p.join(paths.defaultRoot, 'settings.json'));
      await bootstrap.writeAsString('bootstrap');
      final destination = p.join(directory.path, 'moved-data');
      final events = <String>[];
      final storage = service(
        beforeMove: () async => events.add('before'),
        afterMove: () async {
          events.add('after');
          expect(paths.root, destination);
        },
        setStorageBasePath: (path) async {
          events.add('commit');
          expect(await original.exists(), isTrue);
          expect(
            await File(p.join(path, 'cache', 'nested', 'data.bin'))
                .readAsBytes(),
            [1, 2, 3],
          );
          paths.configureBasePath(path);
        },
      );

      final plan = await storage.prepareMove(destination);
      await storage.move(plan!);

      expect(paths.root, destination);
      expect(paths.storageLocation('cache'), p.join(destination, 'cache'));
      expect(
        await Directory(plan.source)
            .list()
            .map((entry) => p.basename(entry.path))
            .toList(),
        ['settings.json'],
      );
      expect(await bootstrap.readAsString(), 'bootstrap');
      expect(
        await File(p.join(destination, 'settings.json')).exists(),
        isFalse,
      );
      expect(await File(paths.file('library.json')).readAsString(), 'library');
      expect(
        await File(paths.file('kernel-packages/version/current.dll'))
            .readAsString(),
        'kernel',
      );
      expect(events, ['before', 'commit', 'after']);
      expect(
        await File(paths.file(p.join('cache', 'nested', 'data.bin')))
            .readAsBytes(),
        [1, 2, 3],
      );
    },
  );

  test('migration waits for direct business work and resumes new work after commit', () async {
    final release = Completer<void>();
    final events = <String>[];
    final resource = ResourceScope.file(paths.file('data/game.json'));
    final active = ResourceCoordinator.shared.run(
      [ResourceAccess.write(resource)],
      () async {
        events.add('active');
        await release.future;
      },
    );
    final paused = Completer<void>();
    final storage = service(
      beforeMove: () async {
        events.add('pause');
        paused.complete();
      },
      setStorageBasePath: (path) async {
        events.add('commit');
        paths.configureBasePath(path);
      },
      afterMove: () async => events.add('resume'),
    );
    final plan = await storage.prepareMove(
      p.join(directory.path, 'coordinated-move'),
    );
    final moving = storage.move(plan!);
    await paused.future;
    // The pause callback finishes before move registers its application claim.
    await Future<void>.delayed(Duration.zero);
    final later = ResourceCoordinator.shared.run([
      ResourceAccess.write(resource),
    ], () async => events.add('later'));
    expect(events, ['active', 'pause']);
    release.complete();
    await Future.wait([active, moving, later]);
    expect(events.indexOf('commit'), greaterThan(events.indexOf('pause')));
    expect(events.indexOf('later'), greaterThan(events.indexOf('commit')));
    expect(events, contains('resume'));
  });

  test(
    'a failed settings commit retains the source and removes the new copy',
    () async {
      final original = File(paths.file('cache/data.bin'));
      await original.writeAsBytes([4, 5, 6]);
      final source = paths.root;
      final destination = p.join(directory.path, 'moved-data');
      final failure = FileSystemException('Settings write failed');
      var resumed = false;
      final storage = service(
        setStorageBasePath: (_) async => throw failure,
        afterMove: () async => resumed = true,
      );
      final plan = await storage.prepareMove(destination);

      await expectLater(storage.move(plan!), throwsA(same(failure)));

      expect(paths.root, source);
      expect(await original.readAsBytes(), [4, 5, 6]);
      expect(await Directory(destination).exists(), isFalse);
      expect(resumed, isTrue);
    },
  );

  test('preparation rejects overlap and nonempty user destinations', () async {
    final storage = service();
    await expectLater(
      storage.prepareMove(paths.storageLocation('downloads')),
      throwsA(
        isA<StorageMoveException>().having(
          (error) => error.failure,
          'failure',
          StorageMoveFailure.overlappingFolder,
        ),
      ),
    );
    final occupied = Directory(p.join(directory.path, 'occupied'));
    await occupied.create();
    final document = File(p.join(occupied.path, 'document.txt'));
    await document.writeAsString('keep');

    await expectLater(
      storage.prepareMove(occupied.path),
      throwsA(
        isA<StorageMoveException>().having(
          (error) => error.failure,
          'failure',
          StorageMoveFailure.nonemptyFolder,
        ),
      ),
    );
    expect(await document.readAsString(), 'keep');
  });

  test(
    'returning to default keeps bootstrap settings and moves all data back',
    () async {
      final custom = p.join(directory.path, 'custom');
      paths.configureBasePath(custom);
      await paths.initialize();
      final bootstrap = File(p.join(paths.defaultRoot, 'settings.json'));
      await bootstrap.writeAsString('keep-settings');
      final original = File(paths.file('data/source.json'));
      await original.writeAsString('data');
      // Only bootstrap files may remain in the default destination.
      for (final name in appStorageDirectories) {
        await Directory(p.join(paths.defaultRoot, name)).delete();
      }
      final storage = service();
      final plan = await storage.prepareMove(paths.defaultRoot);
      await storage.move(plan!);
      expect(paths.root, paths.defaultRoot);
      expect(await bootstrap.readAsString(), 'keep-settings');
      expect(await File(paths.file('data/source.json')).readAsString(), 'data');
      expect(await Directory(custom).exists(), isFalse);
    },
  );

  test('cancellation and pre-move failures resume services without switching roots', () async {
    final original = File(paths.file('cache/data.bin'));
    await original.writeAsBytes(List.filled(2 * 1024 * 1024, 9));
    final source = paths.root;
    final destination = p.join(directory.path, 'cancelled-data');
    var resumed = 0;
    var commits = 0;
    final storage = service(
      setStorageBasePath: (_) async => commits++,
      afterMove: () async => resumed++,
    );
    final task = TaskProgress('cancel', 'move');
    final plan = await storage.prepareMove(destination);
    await expectLater(
      storage.move(
        plan!,
        task: TaskContext(task, () {}),
        onProgress: (progress) {
          if (progress.bytes > 0) task.cancellationRequested = true;
        },
      ),
      throwsA(isA<TaskCancelled>()),
    );
    expect(paths.root, source);
    expect(await original.length(), 2 * 1024 * 1024);
    expect(await Directory(destination).exists(), isFalse);
    expect(commits, 0);
    expect(resumed, 1);

    final failure = StateError('Pause failed');
    final unableToPause = service(
      beforeMove: () async => throw failure,
      afterMove: () async => resumed++,
    );
    await expectLater(unableToPause.move(plan), throwsA(same(failure)));
    expect(resumed, 2);
    expect(paths.root, source);
    expect(await original.exists(), isTrue);
  });

  test(
    'a target populated after preparation is not changed or adopted',
    () async {
      final source = paths.root;
      final destination = p.join(directory.path, 'changed-target');
      final storage = service();
      final plan = await storage.prepareMove(destination);
      final document = File(p.join(destination, 'user.txt'));
      await document.parent.create();
      await document.writeAsString('keep');
      await expectLater(
        storage.move(plan!),
        throwsA(isA<StorageMoveException>()),
      );
      expect(paths.root, source);
      expect(await document.readAsString(), 'keep');
    },
  );

  test(
    'after-move failure reports a committed path and preserves new data',
    () async {
      final sourceFile = File(paths.file('data/source.json'));
      await sourceFile.writeAsString('keep-data');
      final destination = p.join(directory.path, 'committed-data');
      final failure = StateError('Resume failed');
      final storage = service(afterMove: () async => throw failure);
      final plan = await storage.prepareMove(destination);
      await expectLater(
        storage.move(plan!),
        throwsA(
          isA<StorageMoveCommittedException>().having(
            (error) => error.cause,
            'cause',
            same(failure),
          ),
        ),
      );
      expect(paths.root, destination);
      expect(
        await File(paths.file('data/source.json')).readAsString(),
        'keep-data',
      );
      expect(await sourceFile.exists(), isFalse);
    },
  );

  test(
    'cache cleanup keeps local caches when the LAN engine refuses',
    () async {
      final cache = File(paths.file('cache/data.bin'));
      await cache.writeAsBytes([1]);
      var memoryClears = 0;
      var imageClears = 0;
      final storage = service(
        clearLanCache: () async => throw StateError('Active transfers'),
        clearMemoryCache: () => memoryClears++,
        clearImageCache: () => imageClears++,
      );

      await expectLater(storage.clearCache(), throwsStateError);

      expect(await cache.readAsBytes(), [1]);
      expect(memoryClears, 0);
      expect(imageClears, 0);
    },
  );

  test('cache cleanup coordinates LAN, disk and memory caches', () async {
    final cache = File(paths.file('cache/data.bin'));
    await cache.writeAsBytes([1]);
    final backup = File(paths.file('backups/keep.bin'));
    await backup.writeAsBytes([2]);
    final operations = <String>[];
    final storage = service(
      clearLanCache: () async => operations.add('lan'),
      clearMemoryCache: () {
        expect(cache.existsSync(), isFalse);
        operations.add('memory');
      },
      clearImageCache: () => operations.add('images'),
    );

    await storage.clearCache();

    expect(operations, ['lan', 'memory', 'images']);
    expect(await Directory(paths.storageLocation('cache')).exists(), isTrue);
    expect(await backup.readAsBytes(), [2]);
  });
}
