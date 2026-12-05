import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/app_paths.dart';
import '../core/storage_manager.dart';
import '../core/task_center.dart';

const storageCategories = [...appStorageDirectories, 'kernel-backups'];

enum StorageMoveFailure { overlappingFolder, nonemptyFolder }

class StorageMoveException implements Exception {
  const StorageMoveException(this.failure);

  final StorageMoveFailure failure;
}

class StorageMovePlan {
  const StorageMovePlan({
    required this.name,
    required this.source,
    required this.destination,
  });

  final String name;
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
    required this.setStorageLocation,
    required this.lanCacheStats,
    required this.clearLanCache,
    required this.clearMemoryCache,
    required this.clearImageCache,
  });

  final AppPaths paths;
  final Future<void> Function(String name, String path) setStorageLocation;
  final Future<({int bytes, int files})> Function() lanCacheStats;
  final Future<void> Function() clearLanCache;
  final void Function() clearMemoryCache;
  final void Function() clearImageCache;

  String storageLocation(String name) => name == 'kernel-backups'
      ? paths.file(p.join('kernel-packages', 'backup'))
      : paths.storageLocation(name);

  Future<StorageInventory> inspect() async {
    final usage = await Future.wait([
      for (final name in storageCategories)
        measureStorageDirectory(
          storageLocation(name),
        ).then((value) => MapEntry(name, value)),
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

  Future<StorageMovePlan?> prepareMove(String name, String destination) async {
    final source = paths.storageLocation(name);
    final target = p.normalize(p.absolute(destination));
    if (p.equals(source, target)) return null;
    if (storageCategories.any((category) {
      final location = storageLocation(category);
      return p.equals(location, target) ||
          p.isWithin(location, target) ||
          p.isWithin(target, location);
    })) {
      throw const StorageMoveException(StorageMoveFailure.overlappingFolder);
    }
    final directory = Directory(target);
    if (await directory.exists() && !await directory.list().isEmpty) {
      throw const StorageMoveException(StorageMoveFailure.nonemptyFolder);
    }
    return StorageMovePlan(name: name, source: source, destination: target);
  }

  Future<void> move(StorageMovePlan plan, {TaskContext? task}) async {
    await moveStorageDirectory(plan.source, plan.destination, task: task);
    try {
      await setStorageLocation(plan.name, plan.destination);
    } catch (_) {
      await moveStorageDirectory(plan.destination, plan.source);
      rethrow;
    }
  }

  Future<void> clearCache() async {
    await clearLanCache();
    await clearStorageDirectory(paths.storageLocation('cache'));
    clearMemoryCache();
    clearImageCache();
  }
}
