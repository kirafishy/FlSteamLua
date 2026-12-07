import 'package:path/path.dart' as p;

import '../core/app_paths.dart';
import '../core/resource_coordinator.dart';
import '../core/storage_manager.dart';
import '../core/task_center.dart';

export '../core/storage_manager.dart'
    show
        StorageMoveException,
        StorageMoveFailure,
        StorageMoveProgress,
        StorageMoveCommittedException;

const storageCategories = [...appStorageDirectories, 'kernel-backups'];
const _bootstrapFiles = {'settings.json', 'settings.json.tmp'};

class StorageMovePlan {
  const StorageMovePlan({required this.source, required this.destination});

  final String source;
  final String destination;
}

class StorageInventory {
  StorageInventory({
    required Map<String, StorageUsage> usage,
    required this.lanCache,
  }) : usage = Map.unmodifiable(usage);

  final Map<String, StorageUsage> usage;
  final ({int bytes, int files})? lanCache;
}

class DataManagementService {
  DataManagementService({
    required this.paths,
    required this.setStorageBasePath,
    required this.lanCacheStats,
    required this.clearLanCache,
    required this.clearMemoryCache,
    required this.clearImageCache,
    this.beforeMove,
    this.afterMove,
  });

  final AppPaths paths;
  final Future<void> Function(String path) setStorageBasePath;
  final Future<({int bytes, int files})> Function() lanCacheStats;
  final Future<void> Function() clearLanCache;
  final void Function() clearMemoryCache;
  final void Function() clearImageCache;
  final Future<void> Function()? beforeMove;
  final Future<void> Function()? afterMove;

  String storageLocation(String name) => name == 'kernel-backups'
      ? paths.file(p.join('kernel-packages', 'backup'))
      : paths.storageLocation(name);

  Future<StorageInventory> inspect() async {
    final usage = await Future.wait([
      for (final name in storageCategories)
        measureStorageDirectory(storageLocation(name))
            .then((value) => MapEntry(name, value)),
    ]);
    ({int bytes, int files})? lanCache;
    try {
      lanCache = await lanCacheStats();
    } catch (_) {
      // The engine may be stopped while local storage remains inspectable.
      lanCache = null;
    }
    return StorageInventory(usage: Map.fromEntries(usage), lanCache: lanCache);
  }

  Future<StorageMovePlan?> prepareMove(String destination) async {
    final source = paths.root;
    final value = destination.trim();
    if (value.isEmpty || !p.isAbsolute(value)) {
      throw ArgumentError.value(
        destination,
        'destination',
        'Expected absolute path',
      );
    }
    final target = p.normalize(value);
    if (p.equals(source, target)) return null;
    await validateStorageMoveDestination(
      source,
      target,
      preservedDestinationFiles: _preservedDestinationFiles(target),
    );
    return StorageMovePlan(source: source, destination: target);
  }

  Set<String> _preservedDestinationFiles(String destination) =>
      p.equals(destination, paths.defaultRoot) ? _bootstrapFiles : const {};

  Future<void> move(
    StorageMovePlan plan, {
    TaskContext? task,
    void Function(StorageMoveProgress progress)? onProgress,
  }) async {
    var committed = false;
    try {
      await beforeMove?.call();
      await ResourceCoordinator.shared.run(
        [ResourceAccess.write(ResourceScope.application())],
        () => moveStorageDirectory(
          plan.source,
          plan.destination,
          task: task,
          commit: () async {
            await setStorageBasePath(plan.destination);
            committed = true;
          },
          include: (relative) =>
              p.dirname(relative) != '.' || !_bootstrapFiles.contains(relative),
          preservedDestinationFiles: _preservedDestinationFiles(
            plan.destination,
          ),
          onProgress: onProgress,
        ),
      );
      task?.setOutputPath(plan.destination);
    } finally {
      try {
        await afterMove?.call();
      } catch (error, stack) {
        if (committed) {
          Error.throwWithStackTrace(
            StorageMoveCommittedException(error),
            stack,
          );
        }
        rethrow;
      }
    }
  }

  Future<void> clearCache() async {
    await clearLanCache();
    await clearStorageDirectory(paths.storageLocation('cache'));
    clearMemoryCache();
    clearImageCache();
  }
}
