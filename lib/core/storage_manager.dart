import 'dart:io';

import 'package:path/path.dart' as p;

import 'task_center.dart';

class StorageUsage {
  const StorageUsage({required this.bytes, required this.files});

  final int bytes;
  final int files;
}

enum StorageMoveFailure { overlappingFolder, nonemptyFolder }

class StorageMoveException implements Exception {
  const StorageMoveException(this.failure);

  final StorageMoveFailure failure;
}

class StorageMoveCommittedException implements Exception {
  const StorageMoveCommittedException(this.cause);

  final Object cause;

  @override
  String toString() => cause.toString();
}

class StorageMoveProgress {
  const StorageMoveProgress({
    required this.relativePath,
    required this.bytes,
    required this.totalBytes,
    required this.files,
    required this.totalFiles,
  });

  final String relativePath;
  final int bytes;
  final int totalBytes;
  final int files;
  final int totalFiles;

  double get fraction => totalBytes > 0
      ? bytes / totalBytes
      : totalFiles > 0
      ? files / totalFiles
      : 1;
}

Future<StorageUsage> measureStorageDirectory(String path) async {
  final directory = Directory(path);
  if (!await directory.exists()) {
    return const StorageUsage(bytes: 0, files: 0);
  }
  var bytes = 0;
  var files = 0;
  await for (final entity in directory.list(
    recursive: true,
    followLinks: false,
  )) {
    if (entity is Link) continue;
    if (entity is File) {
      files++;
      bytes += await entity.length();
    }
  }
  return StorageUsage(bytes: bytes, files: files);
}

Future<void> clearStorageDirectory(String path) async {
  final directory = Directory(path);
  if (await directory.exists()) await directory.delete(recursive: true);
  await directory.create(recursive: true);
}

Future<void> moveStorageDirectory(
  String sourcePath,
  String destinationPath, {
  TaskContext? task,
  Future<void> Function()? commit,
  bool Function(String relativePath)? include,
  Set<String> preservedDestinationFiles = const {},
  void Function(StorageMoveProgress progress)? onProgress,
}) async {
  final source = Directory(p.normalize(p.absolute(sourcePath)));
  final destination = Directory(p.normalize(p.absolute(destinationPath)));
  if (p.equals(source.path, destination.path)) return;
  await validateStorageMoveDestination(
    source.path,
    destination.path,
    preservedDestinationFiles: preservedDestinationFiles,
  );

  final files = <({File file, String relative, int size})>[];
  final directories = <Directory>[];
  if (await source.exists()) {
    await for (final entity in source.list(
      recursive: true,
      followLinks: false,
    )) {
      task?.checkCancelled();
      final relative = p.relative(entity.path, from: source.path);
      if (include != null && !include(relative)) continue;
      if (entity is Link) {
        throw FileSystemException(
          'Linked storage entries are not supported',
          entity.path,
        );
      }
      if (entity is Directory) {
        directories.add(entity);
      } else if (entity is File) {
        files.add((
          file: entity,
          relative: relative,
          size: await entity.length(),
        ));
      }
    }
  }
  final totalBytes = files.fold<int>(0, (sum, entry) => sum + entry.size);
  var bytes = 0;
  var processed = 0;
  void report(String relativePath) {
    onProgress?.call(
      StorageMoveProgress(
        relativePath: relativePath,
        bytes: bytes,
        totalBytes: totalBytes,
        files: processed,
        totalFiles: files.length,
      ),
    );
  }

  final createdFiles = <File>[];
  final createdDirectories = <Directory>[];
  Future<void> createDirectory(String path) async {
    final directory = Directory(path);
    if (await directory.exists()) return;
    await createDirectory(p.dirname(path));
    await directory.create();
    createdDirectories.add(directory);
  }

  Future<void> removeEmptyDirectories(Iterable<Directory> entries) async {
    for (final entry in entries) {
      if (await entry.exists() &&
          await entry.list(followLinks: false).isEmpty) {
        await entry.delete();
      }
    }
  }

  var committed = false;
  try {
    await createDirectory(destination.path);
    report('');
    for (final directory in directories) {
      task?.checkCancelled();
      await createDirectory(
        p.join(destination.path, p.relative(directory.path, from: source.path)),
      );
    }
    for (final entry in files) {
      task?.checkCancelled();
      final target = File(p.join(destination.path, entry.relative));
      await createDirectory(target.parent.path);
      await target.create(exclusive: true);
      createdFiles.add(target);
      final input = await entry.file.open();
      RandomAccessFile? output;
      try {
        output = await target.open(mode: FileMode.writeOnly);
        while (true) {
          task?.checkCancelled();
          final chunk = await input.read(1024 * 1024);
          if (chunk.isEmpty) break;
          await output.writeFrom(chunk);
          bytes += chunk.length;
          report(entry.relative);
        }
        await output.flush();
      } finally {
        await input.close();
        await output?.close();
      }
      processed++;
      report(entry.relative);
    }
    task?.checkCancelled();
    await commit?.call();
    committed = true;
  } catch (_) {
    if (!committed) {
      for (final file in createdFiles.reversed) {
        if (await file.exists()) await file.delete();
      }
      await removeEmptyDirectories(createdDirectories.reversed);
    }
    rethrow;
  }

  try {
    for (final entry in files) {
      await entry.file.delete();
    }
    directories.sort(
      (a, b) => p.split(b.path).length.compareTo(p.split(a.path).length),
    );
    await removeEmptyDirectories([...directories, source]);
  } catch (error, stack) {
    Error.throwWithStackTrace(StorageMoveCommittedException(error), stack);
  }
}

Future<void> validateStorageMoveDestination(
  String source,
  String destination, {
  Set<String> preservedDestinationFiles = const {},
}) async {
  final resolvedSource = await _resolveStorageDirectory(source);
  final resolvedDestination = await _resolveStorageDirectory(destination);
  if (p.equals(resolvedSource, resolvedDestination) ||
      p.isWithin(resolvedSource, resolvedDestination) ||
      p.isWithin(resolvedDestination, resolvedSource)) {
    throw const StorageMoveException(StorageMoveFailure.overlappingFolder);
  }
  final target = Directory(destination);
  if (await target.exists()) {
    await for (final entry in target.list(followLinks: false)) {
      if (entry is File &&
          preservedDestinationFiles.contains(p.basename(entry.path))) {
        continue;
      }
      throw const StorageMoveException(StorageMoveFailure.nonemptyFolder);
    }
  }
}

Future<String> _resolveStorageDirectory(String path) async {
  final absolute = p.normalize(p.absolute(path));
  final type = await FileSystemEntity.type(absolute, followLinks: false);
  if (type == FileSystemEntityType.directory) {
    return Directory(absolute).resolveSymbolicLinks();
  }
  if (type != FileSystemEntityType.notFound) {
    throw FileSystemException(
      'Expected an unlinked storage directory',
      absolute,
    );
  }
  if (p.equals(absolute, p.dirname(absolute))) {
    throw FileSystemException('Storage volume does not exist', absolute);
  }
  final parent = await _resolveStorageDirectory(p.dirname(absolute));
  return p.join(parent, p.basename(absolute));
}

String formatStorageBytes(num bytes) {
  if (bytes < 1024) return '${bytes.round()} B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final digits = value >= 100
      ? 0
      : value >= 10
      ? 1
      : 2;
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}
