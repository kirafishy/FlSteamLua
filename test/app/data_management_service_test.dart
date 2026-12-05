import 'dart:io';

import 'package:fl_steam_lua/app/data_management_service.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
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
    Future<void> Function(String name, String path)? setStorageLocation,
    Future<void> Function()? clearLanCache,
    void Function()? clearMemoryCache,
    void Function()? clearImageCache,
  }) => DataManagementService(
    paths: paths,
    setStorageLocation:
        setStorageLocation ??
        (name, path) async {
          paths.configureStorageLocations({
            ...paths.storageLocations,
            name: path,
          });
        },
    lanCacheStats: () async => (bytes: 0, files: 0),
    clearLanCache: clearLanCache ?? () async {},
    clearMemoryCache: clearMemoryCache ?? () {},
    clearImageCache: clearImageCache ?? () {},
  );

  test('moving storage commits its path after moving nested files', () async {
    final original = File(paths.file(p.join('cache', 'nested', 'data.bin')));
    await original.parent.create(recursive: true);
    await original.writeAsBytes([1, 2, 3]);
    final destination = p.join(directory.path, 'moved-cache');
    final storage = service(
      setStorageLocation: (name, path) async {
        expect(await original.exists(), isFalse);
        expect(await File(p.join(path, 'nested', 'data.bin')).readAsBytes(), [
          1,
          2,
          3,
        ]);
        paths.configureStorageLocations({name: path});
      },
    );

    final plan = await storage.prepareMove('cache', destination);
    await storage.move(plan!);

    expect(paths.storageLocation('cache'), destination);
    expect(await Directory(plan.source).exists(), isFalse);
    expect(
      await File(
        paths.file(p.join('cache', 'nested', 'data.bin')),
      ).readAsBytes(),
      [1, 2, 3],
    );
  });

  test('a failed settings commit moves all files back to the source', () async {
    final original = File(paths.file('cache/data.bin'));
    await original.writeAsBytes([4, 5, 6]);
    final source = paths.storageLocation('cache');
    final destination = p.join(directory.path, 'moved-cache');
    final failure = FileSystemException('Settings write failed');
    final storage = service(setStorageLocation: (_, _) async => throw failure);
    final plan = await storage.prepareMove('cache', destination);

    await expectLater(storage.move(plan!), throwsA(same(failure)));

    expect(paths.storageLocation('cache'), source);
    expect(await original.readAsBytes(), [4, 5, 6]);
    expect(await Directory(destination).exists(), isFalse);
  });

  test('preparation rejects overlap and nonempty user destinations', () async {
    final storage = service();
    await expectLater(
      storage.prepareMove('cache', paths.storageLocation('downloads')),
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
      storage.prepareMove('cache', occupied.path),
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
