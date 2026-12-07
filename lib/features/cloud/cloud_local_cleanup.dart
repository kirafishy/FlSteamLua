// Business rules adapted from CloudRedirect d00e36704873ac580c18b326eadd5a3a35bacfc1.
// Copyright (c) 2026 Selectively11. SPDX-License-Identifier: MIT
// Full permission notice: assets/licenses/CloudRedirect-MIT.txt.
// The host owns previews, verified backups and Steam process coordination.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../core/steam_process_actions.dart';
import '../../core/task_center.dart';
import '../../core/resource_coordinator.dart';
import '../library/kv1.dart';

enum CloudCleanupKind {
  ghost,
  foreignAppId,
  mangled,
  crossAppName,
  unknown,
  tracked,
}

class CloudCleanupItem {
  const CloudCleanupItem({
    required this.appId,
    required this.accountId,
    required this.path,
    required this.relativePath,
    required this.kind,
    required this.size,
    required this.sha256Digest,
    required this.removable,
    this.cachePath,
    this.cacheKey,
    this.metadataOnly = false,
  });

  final int appId, size;
  final String accountId, path, relativePath, sha256Digest;
  final CloudCleanupKind kind;
  final bool removable, metadataOnly;
  final String? cachePath, cacheKey;
  String get id => '$accountId/$appId/$path/${cacheKey ?? ''}';
}

class CloudCleanupScan {
  CloudCleanupScan({required this.items, this.unresolved = const []})
    : _caches = const {};

  CloudCleanupScan._(this.items, this.unresolved, this._caches);

  final List<CloudCleanupItem> items;
  final List<String> unresolved;
  final Map<String, _FileSnapshot> _caches;
}

class CloudCleanupBackup {
  const CloudCleanupBackup({
    required this.path,
    required this.createdAt,
    required this.files,
    required this.size,
  });

  final String path;
  final DateTime createdAt;
  final List<String> files;
  final int size;
}

/// File-system work runs outside the Flutter isolate. Mutation always checks
/// Steam at its boundary and snapshots every source before changing any file.
class CloudLocalCleanup {
  CloudLocalCleanup({
    required this.steamPath,
    required this.kernelRoot,
    required this.backupRoot,
    required this.isSteamRunning,
    ResourceCoordinator? coordinator,
  }) : coordinator = coordinator ?? ResourceCoordinator.shared;

  final String steamPath, kernelRoot, backupRoot;
  final Future<bool> Function() isSteamRunning;
  final ResourceCoordinator coordinator;

  Future<CloudCleanupScan> scanContamination() {
    if (!p.isAbsolute(steamPath) || !p.isAbsolute(kernelRoot)) {
      throw const FormatException('Cloud cleanup paths must be absolute');
    }
    final steam = steamPath, kernel = kernelRoot;
    return Isolate.run(() => _scanContamination(steam, kernel));
  }

  Future<CloudCleanupBackup> clean(
    CloudCleanupScan scan,
    Set<String> selection, {
    TaskContext? context,
  }) => coordinator.run([
    for (final item in scan.items.where(
      (item) => selection.contains(item.id),
    )) ...[
      ResourceAccess.write(ResourceScope.file(item.path)),
      if (item.cachePath != null)
        ResourceAccess.write(ResourceScope.file(item.cachePath!)),
    ],
  ], () => _clean(scan, selection, context: context));

  Future<CloudCleanupBackup> _clean(
    CloudCleanupScan scan,
    Set<String> selection, {
    TaskContext? context,
  }) async {
    final items = scan.items
        .where((item) => selection.contains(item.id))
        .toList();
    if (items.length != selection.length ||
        items.isEmpty ||
        items.any((item) => !item.removable)) {
      throw const FormatException(
        'Select removable files from the current preview',
      );
    }
    await _requireStopped();
    context?.checkCancelled();
    final changes = await Isolate.run(() => _changes(scan, items));
    final root = backupRoot;
    final backup = await Isolate.run(() => _createBackup(root, changes));
    context?.setOutputPath(backup.path);
    // Cancellation during copying leaves the verified backup and all sources.
    context?.checkCancelled();
    await _requireStopped();
    final changed = <_FileChange>[];
    try {
      for (var i = 0; i < changes.length; i++) {
        context?.checkCancelled();
        final change = changes[i];
        await Isolate.run(() {
          _assertSnapshot(change.path, change.before);
          if (change.after == null) {
            File(change.path).deleteSync();
          } else {
            _writeAtomic(change.path, change.after!);
          }
        });
        changed.add(change);
        context?.reportProgress(change.path, (i + 1) / changes.length);
      }
      context?.checkCancelled();
    } catch (_) {
      await Isolate.run(() => _rollback(backup.path, changes, changed));
      rethrow;
    }
    return backup;
  }

  Future<List<CloudCleanupBackup>> backups() {
    final root = backupRoot;
    return Isolate.run(() {
      final directory = Directory(root);
      if (!directory.existsSync()) return <CloudCleanupBackup>[];
      final values = <CloudCleanupBackup>[];
      for (final folder
          in directory.listSync(followLinks: false).whereType<Directory>()) {
        final manifest = File(p.join(folder.path, 'manifest.json'));
        if (!manifest.existsSync()) continue;
        final data = _readBackup(root, folder.path);
        values.add(_backupInfo(folder.path, data));
      }
      return values..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    });
  }

  /// Restore backs up conflicts first. The immutable original backup remains
  /// available for another restore; no existing bytes are silently discarded.
  Future<CloudCleanupBackup?> restore(
    CloudCleanupBackup backup, {
    TaskContext? context,
  }) => coordinator.run([
    ResourceAccess.read(ResourceScope.file(backup.path)),
    for (final path in backup.files)
      ResourceAccess.write(ResourceScope.file(path)),
  ], () => _restore(backup, context: context));

  Future<CloudCleanupBackup?> _restore(
    CloudCleanupBackup backup, {
    TaskContext? context,
  }) async {
    await _requireStopped();
    final root = backupRoot;
    final changes = await Isolate.run(() {
      final data = _readBackup(root, backup.path);
      _verifyBackup(backup.path, data);
      final paths = [
        for (final file in data['files'] as List) file['path'] as String,
      ];
      if (paths.length != backup.files.length ||
          paths.any((path) => !backup.files.contains(path))) {
        throw const FormatException(
          'Cleanup backup targets changed; review again',
        );
      }
      return [
        for (final record in data['files'] as List)
          _RestoreFile(
            record['path'] as String,
            p.join(backup.path, 'files', '${record['index']}.bin'),
            record['sha256'] as String,
          ),
      ];
    });
    context?.checkCancelled();
    final conflictChanges = await Isolate.run(
      () => [
        for (final change in changes)
          if (File(change.path).existsSync())
            _FileChange(
              change.path,
              _snapshot(_checkedFile(change.path)),
              null,
            ),
      ],
    );
    final conflictBackup = conflictChanges.isEmpty
        ? null
        : await Isolate.run(() => _createBackup(root, conflictChanges));
    await _requireStopped();
    final applied = <_RestoreFile>[];
    try {
      for (final change in changes) {
        context?.checkCancelled();
        await Isolate.run(() {
          final previous = conflictChanges
              .where((v) => p.equals(v.path, change.path))
              .firstOrNull;
          if (previous != null) {
            _assertSnapshot(change.path, previous.before);
          } else if (FileSystemEntity.typeSync(
                change.path,
                followLinks: false,
              ) !=
              FileSystemEntityType.notFound) {
            throw FileSystemException(
              'Restore destination changed',
              change.path,
            );
          }
          _checkAncestors(change.path);
          _copyAtomic(change.copyPath, change.path, change.digest);
        });
        applied.add(change);
      }
    } catch (_) {
      await Isolate.run(() {
        for (final change in applied.reversed) {
          final old = conflictChanges
              .where((v) => p.equals(v.path, change.path))
              .firstOrNull;
          if (old == null) {
            File(change.path).deleteSync();
          } else {
            final index = conflictChanges.indexOf(old);
            _copyAtomic(
              p.join(conflictBackup!.path, 'files', '$index.bin'),
              old.path,
              old.before.digest,
            );
          }
        }
      });
      rethrow;
    }
    context?.setOutputPath(conflictBackup?.path ?? backup.path);
    return conflictBackup;
  }

  Future<void> _requireStopped() async {
    if (await isSteamRunning()) throw const SteamRunningException();
  }
}

CloudCleanupScan _scanContamination(String steam, String kernel) {
  final apps = <int>{};
  for (final root in {steam, kernel}) {
    final lua = Directory(p.join(root, 'config', 'stplug-in'));
    if (!lua.existsSync()) continue;
    for (final file in lua.listSync(followLinks: false).whereType<File>()) {
      if (p.extension(file.path).toLowerCase() != '.lua') continue;
      final app = int.tryParse(p.basenameWithoutExtension(file.path));
      if (app == null || app <= 0 || app == 7 || app == 760) continue;
      if (file.readAsLinesSync().any(
        (line) => RegExp('^\\s*addappid\\(\\s*$app\\s*[,)]').hasMatch(line),
      )) {
        apps.add(app);
      }
    }
  }
  final userdata = Directory(p.join(steam, 'userdata'));
  final findings = <CloudCleanupItem>[];
  final snapshots = <String, _FileSnapshot>{};
  final unresolved = <String>[];
  if (!userdata.existsSync()) {
    return CloudCleanupScan(items: findings);
  }
  for (final account
      in userdata.listSync(followLinks: false).whereType<Directory>()) {
    final id = p.basename(account.path);
    if (!RegExp(r'^\d+$').hasMatch(id)) continue;
    _checkAncestors(account.path);
    final caches = <int, Map<String, dynamic>>{};
    final cross = <String, Set<int>>{};
    final skippedApps = <int>{};
    for (final app in apps) {
      final file = File(p.join(account.path, '$app', 'remotecache.vdf'));
      if (!file.existsSync()) continue;
      try {
        _checkedFile(file.path);
        final root = Kv1.parse(file.readAsStringSync());
        final section = root['$app'];
        if (section is! Map<String, dynamic>) {
          throw FormatException('Invalid remotecache.vdf for $app');
        }
        snapshots[file.path] = _snapshot(file.path);
        caches[app] = {
          for (final entry in section.entries)
            if (entry.value is Map<String, dynamic>)
              entry.key.replaceAll('\\', '/').toLowerCase(): entry.value,
        };
      } on FormatException {
        unresolved.add(file.path);
        skippedApps.add(app);
        continue;
      } on FileSystemException {
        unresolved.add(file.path);
        skippedApps.add(app);
        continue;
      }
      for (final name in caches[app]!.keys) {
        cross.putIfAbsent(name, () => <int>{}).add(app);
      }
    }
    for (final app in apps) {
      // An unreadable index cannot establish whether its save files are tracked.
      if (skippedApps.contains(app)) continue;
      final remote = Directory(p.join(account.path, '$app', 'remote'));
      final cache = p.join(account.path, '$app', 'remotecache.vdf');
      final entries = caches[app] ?? const <String, dynamic>{};
      final seen = <String>{};
      if (remote.existsSync()) {
        _checkAncestors(remote.path);
        for (final entity in remote.listSync(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is Link) {
            unresolved.add(entity.path);
            continue;
          }
          if (entity is! File) continue;
          final file = _checkedFile(entity.path);
          final name = p
              .relative(file, from: remote.path)
              .replaceAll('\\', '/');
          final normalized = name.toLowerCase();
          seen.add(normalized);
          final entry = entries[normalized] as Map<String, dynamic>?;
          final embedded = int.tryParse(
            RegExp(r'^([0-9]{3,10})/').firstMatch(name)?.group(1) ?? '',
          );
          final mangled = int.tryParse(
            RegExp(r'^([0-9]{3,10})_%[^%]+%').firstMatch(name)?.group(1) ?? '',
          );
          final CloudCleanupKind kind;
          if (entry != null && _ghost(entry)) {
            kind = CloudCleanupKind.ghost;
          } else if (entry != null) {
            kind = (cross[normalized]?.length ?? 0) > 1
                ? CloudCleanupKind.crossAppName
                : CloudCleanupKind.tracked;
          } else if (embedded != null && embedded != app) {
            kind = CloudCleanupKind.foreignAppId;
          } else if (mangled != null && mangled != app) {
            kind = CloudCleanupKind.mangled;
          } else if ((cross[normalized] ?? {}).any((other) => other != app)) {
            kind = CloudCleanupKind.crossAppName;
          } else {
            kind = CloudCleanupKind.unknown;
          }
          final snapshot = _snapshot(file);
          findings.add(
            CloudCleanupItem(
              appId: app,
              accountId: id,
              path: file,
              relativePath: name,
              kind: kind,
              size: snapshot.size,
              sha256Digest: snapshot.digest,
              removable: {
                CloudCleanupKind.ghost,
                CloudCleanupKind.foreignAppId,
                CloudCleanupKind.mangled,
              }.contains(kind),
              cachePath: snapshots.containsKey(cache) ? cache : null,
              cacheKey: name,
            ),
          );
        }
      }
      for (final entry in entries.entries) {
        if (!seen.contains(entry.key) &&
            _ghost(entry.value as Map<String, dynamic>)) {
          findings.add(
            CloudCleanupItem(
              appId: app,
              accountId: id,
              path: cache,
              relativePath: entry.key,
              kind: CloudCleanupKind.ghost,
              size: 0,
              sha256Digest: snapshots[cache]!.digest,
              removable: true,
              metadataOnly: true,
              cachePath: cache,
              cacheKey: entry.key,
            ),
          );
        }
      }
    }
  }
  return CloudCleanupScan._(
    findings..sort((a, b) => a.path.compareTo(b.path)),
    unresolved,
    snapshots,
  );
}

bool _ghost(Map<String, dynamic> entry) =>
    '${entry['size']}' == '0' &&
    '${entry['syncstate']}' == '2' &&
    RegExp(r'^0{40}$').hasMatch('${entry['sha']}');

class _FileSnapshot {
  const _FileSnapshot(this.size, this.digest);
  final int size;
  final String digest;
}

class _FileChange {
  const _FileChange(this.path, this.before, this.after);
  final String path;
  final _FileSnapshot before;
  final List<int>? after;
}

class _RestoreFile {
  const _RestoreFile(this.path, this.copyPath, this.digest);
  final String path, copyPath, digest;
}

List<_FileChange> _changes(
  CloudCleanupScan scan,
  List<CloudCleanupItem> items,
) {
  final changes = <_FileChange>[];
  final cacheRemovals = <String, Set<String>>{};
  for (final item in items) {
    if (!item.metadataOnly) {
      changes.add(
        _FileChange(
          item.path,
          _FileSnapshot(item.size, item.sha256Digest),
          null,
        ),
      );
    }
    if (item.cachePath != null) {
      cacheRemovals
          .putIfAbsent(item.cachePath!, () => <String>{})
          .add(item.cacheKey!.toLowerCase());
    }
  }
  for (final removal in cacheRemovals.entries) {
    final before = scan._caches[removal.key]!;
    _assertSnapshot(removal.key, before);
    final data = Kv1.parse(File(removal.key).readAsStringSync());
    for (final section in data.values.whereType<Map<String, dynamic>>()) {
      section.removeWhere(
        (key, value) =>
            value is Map &&
            removal.value.contains(key.replaceAll('\\', '/').toLowerCase()),
      );
    }
    changes.add(
      _FileChange(removal.key, before, utf8.encode(Kv1.stringify(data))),
    );
  }
  return changes;
}

CloudCleanupBackup _createBackup(String root, List<_FileChange> changes) {
  final directory = Directory(root)..createSync(recursive: true);
  _checkAncestors(directory.path);
  final target = directory.createTempSync('cleanup-');
  final files = Directory(p.join(target.path, 'files'))..createSync();
  final records = <Map<String, dynamic>>[];
  for (var i = 0; i < changes.length; i++) {
    final change = changes[i];
    _assertSnapshot(change.path, change.before);
    final copy = File(change.path).copySync(p.join(files.path, '$i.bin'));
    if (_snapshot(copy.path).digest != change.before.digest) {
      throw FileSystemException('Cleanup backup checksum mismatch', copy.path);
    }
    records.add({
      'index': i,
      'path': change.path,
      'size': change.before.size,
      'sha256': change.before.digest,
    });
  }
  final data = <String, dynamic>{
    'version': 1,
    'created_at': DateTime.now().toUtc().toIso8601String(),
    'files': records,
  };
  _writeAtomic(
    p.join(target.path, 'manifest.json'),
    utf8.encode(jsonEncode(data)),
  );
  _verifyBackup(target.path, data);
  return _backupInfo(target.path, data);
}

CloudCleanupBackup _backupInfo(String path, Map<String, dynamic> data) =>
    CloudCleanupBackup(
      path: path,
      createdAt: DateTime.parse(data['created_at'] as String),
      files: [for (final item in data['files'] as List) item['path'] as String],
      size: (data['files'] as List).fold<int>(
        0,
        (sum, item) => sum + (item['size'] as int),
      ),
    );

Map<String, dynamic> _readBackup(String root, String path) {
  final normalized = p.normalize(p.absolute(path));
  if (!p.isWithin(p.normalize(p.absolute(root)), normalized)) {
    throw const FormatException('Invalid cleanup backup directory');
  }
  _checkAncestors(normalized);
  final file = _checkedFile(p.join(normalized, 'manifest.json'));
  final value = jsonDecode(File(file).readAsStringSync());
  if (value is! Map<String, dynamic> ||
      value['version'] != 1 ||
      value['created_at'] is! String ||
      DateTime.tryParse(value['created_at'] as String) == null ||
      value['files'] is! List) {
    throw const FormatException('Invalid cleanup backup manifest');
  }
  final paths = <String>{};
  var index = 0;
  for (final item in value['files'] as List) {
    if (item is! Map ||
        item['index'] != index++ ||
        item['path'] is! String ||
        item['size'] is! int ||
        (item['size'] as int) < 0 ||
        item['sha256'] is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item['sha256'] as String)) {
      throw const FormatException('Invalid cleanup backup file');
    }
    final target = item['path'] as String;
    if (!p.isAbsolute(target) ||
        p.normalize(target) != target ||
        !paths.add(target.toLowerCase()) ||
        p.dirname(target) == target) {
      throw const FormatException('Invalid cleanup restore path');
    }
    _checkAncestors(target);
  }
  return value;
}

void _verifyBackup(String path, Map<String, dynamic> data) {
  for (final record in data['files'] as List) {
    final file = _checkedFile(p.join(path, 'files', '${record['index']}.bin'));
    _assertSnapshot(
      file,
      _FileSnapshot(record['size'] as int, record['sha256'] as String),
    );
  }
}

void _rollback(
  String backup,
  List<_FileChange> all,
  List<_FileChange> changed,
) {
  for (final change in changed.reversed) {
    _copyAtomic(
      p.join(backup, 'files', '${all.indexOf(change)}.bin'),
      change.path,
      change.before.digest,
    );
  }
}

String _checkedFile(String path) {
  final full = p.normalize(p.absolute(path));
  _checkAncestors(full);
  if (FileSystemEntity.typeSync(full, followLinks: false) !=
      FileSystemEntityType.file) {
    throw FileSystemException('Expected a regular save file', full);
  }
  return full;
}

void _checkAncestors(String path) {
  var current = p.normalize(p.absolute(path));
  while (true) {
    if (FileSystemEntity.typeSync(current, followLinks: false) ==
        FileSystemEntityType.link) {
      throw FileSystemException(
        'Linked cleanup paths are not supported',
        current,
      );
    }
    final parent = p.dirname(current);
    if (parent == current) break;
    current = parent;
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

_FileSnapshot _snapshot(String path) {
  final input = File(path).openSync();
  final result = _DigestSink();
  final sink = sha256.startChunkedConversion(result);
  var size = 0;
  try {
    while (true) {
      final bytes = input.readSync(1024 * 1024);
      if (bytes.isEmpty) break;
      size += bytes.length;
      sink.add(bytes);
    }
  } finally {
    input.closeSync();
    sink.close();
  }
  return _FileSnapshot(size, result.value.toString());
}

void _assertSnapshot(String path, _FileSnapshot expected) {
  final actual = _snapshot(_checkedFile(path));
  if (actual.size != expected.size || actual.digest != expected.digest) {
    throw FileSystemException('Save files changed; scan again', path);
  }
}

void _writeAtomic(String path, List<int> bytes) {
  final target = File(path);
  target.parent.createSync(recursive: true);
  final staged = File(
    '$path.flsteam-cleanup-${DateTime.now().microsecondsSinceEpoch}',
  );
  try {
    staged.writeAsBytesSync(bytes, flush: true);
    staged.renameSync(path);
  } finally {
    if (staged.existsSync()) staged.deleteSync();
  }
}

void _copyAtomic(String source, String path, String digest) {
  final target = File(path);
  target.parent.createSync(recursive: true);
  final staged = File(
    '$path.flsteam-restore-${DateTime.now().microsecondsSinceEpoch}',
  );
  try {
    File(source).copySync(staged.path);
    if (_snapshot(staged.path).digest != digest) {
      throw FileSystemException('Cleanup restore checksum mismatch', source);
    }
    staged.renameSync(path);
  } finally {
    if (staged.existsSync()) staged.deleteSync();
  }
}
