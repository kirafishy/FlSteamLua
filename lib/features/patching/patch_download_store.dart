import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../core/app_paths.dart';
import 'game_patch_source.dart';

enum PatchSource { catalog, onlineFix, local }

class GamePatchDownloadRecord {
  const GamePatchDownloadRecord({
    required this.id,
    required this.resourceId,
    required this.source,
    required this.name,
    required this.archiveRelativePath,
    required this.archiveSha256,
    required this.sourceUrl,
    required this.bytes,
    required this.downloadedAt,
    required this.isConfigurationScript,
    this.appId,
    this.kind,
    this.suffix = '',
    this.buildId,
    this.instructions = '',
    this.password = '',
  });

  final String id;
  final String resourceId;
  final PatchSource source;
  final String name;
  final int? appId;
  final GamePatchKind? kind;
  final String suffix;
  final String? buildId;
  final String archiveRelativePath;
  final String archiveSha256;
  final String sourceUrl;
  final String instructions;
  final String password;
  final int bytes;
  final DateTime downloadedAt;
  final bool isConfigurationScript;

  GamePatchDownloadRecord bindTo(int appId) => GamePatchDownloadRecord(
    id: id,
    resourceId: resourceId,
    source: source,
    name: name,
    appId: appId,
    kind: kind,
    suffix: suffix,
    buildId: buildId,
    archiveRelativePath: archiveRelativePath,
    archiveSha256: archiveSha256,
    sourceUrl: sourceUrl,
    instructions: instructions,
    password: password,
    bytes: bytes,
    downloadedAt: downloadedAt,
    isConfigurationScript: isConfigurationScript,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'resourceId': resourceId,
    'source': source.name,
    'name': name,
    'appId': appId,
    'kind': kind?.name,
    'suffix': suffix,
    'buildId': buildId,
    'archiveRelativePath': archiveRelativePath,
    'archiveSha256': archiveSha256,
    'sourceUrl': sourceUrl,
    'instructions': instructions,
    'password': password,
    'bytes': bytes,
    'downloadedAt': downloadedAt.toUtc().toIso8601String(),
    'isConfigurationScript': isConfigurationScript,
  };

  factory GamePatchDownloadRecord.fromJson(Map<String, dynamic> json) {
    final source = PatchSource.values
        .where((value) => value.name == json['source'])
        .firstOrNull;
    final kind = GamePatchKind.values
        .where((value) => value.name == json['kind'])
        .firstOrNull;
    final id = json['id'];
    final resourceId = json['resourceId'];
    final name = json['name'];
    final appId = json['appId'];
    final suffix = json['suffix'];
    final archiveRelativePath = json['archiveRelativePath'];
    final archiveSha256 = json['archiveSha256'];
    final sourceUrl = json['sourceUrl'];
    final instructions = json['instructions'];
    final password = json['password'];
    final bytes = json['bytes'];
    final downloadedAt = DateTime.tryParse('${json['downloadedAt'] ?? ''}');
    final isConfigurationScript = json['isConfigurationScript'];
    if (source == null ||
        (json['kind'] != null && kind == null) ||
        id is! String ||
        id.isEmpty ||
        resourceId is! String ||
        resourceId.isEmpty ||
        name is! String ||
        name.isEmpty ||
        (appId != null && (appId is! int || appId <= 0)) ||
        suffix is! String ||
        archiveRelativePath is! String ||
        !_isManagedRelativePath(archiveRelativePath) ||
        archiveSha256 is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(archiveSha256) ||
        sourceUrl is! String ||
        instructions is! String ||
        password is! String ||
        bytes is! int ||
        bytes < 0 ||
        downloadedAt == null ||
        isConfigurationScript is! bool ||
        (json['buildId'] != null && json['buildId'] is! String)) {
      throw const FormatException('Invalid downloaded patch record');
    }
    return GamePatchDownloadRecord(
      id: id,
      resourceId: resourceId,
      source: source,
      name: name,
      appId: appId as int?,
      kind: kind,
      suffix: suffix,
      buildId: json['buildId'] as String?,
      archiveRelativePath: archiveRelativePath,
      archiveSha256: archiveSha256,
      sourceUrl: sourceUrl,
      instructions: instructions,
      password: password,
      bytes: bytes,
      downloadedAt: downloadedAt.toLocal(),
      isConfigurationScript: isConfigurationScript,
    );
  }

  static bool _isManagedRelativePath(String value) {
    if (RegExp(r'[\\:<>"|?*\x00-\x1f]').hasMatch(value) ||
        value.endsWith('.') ||
        value.endsWith(' ')) {
      return false;
    }
    final parts = p.posix.split(value);
    return !p.posix.isAbsolute(value) &&
        parts.length == 4 &&
        parts[0] == 'downloads' &&
        parts[1] == 'patches' &&
        (parts[2] == 'archives' || RegExp(r'^[1-9]\d*$').hasMatch(parts[2])) &&
        parts.every((part) => part.isNotEmpty && part != '.' && part != '..');
  }
}

class GamePatchDownloadStore {
  GamePatchDownloadStore(this.paths);

  final AppPaths paths;
  static final Map<String, Future<void>> _queues = {};

  File get file => File(paths.file('data/patch-downloads.json'));

  Future<T> _serial<T>(Future<T> Function() operation) {
    final key = p.normalize(p.absolute(file.path)).toLowerCase();
    final result = (_queues[key] ?? Future<void>.value()).then(
      (_) => operation(),
    );
    final tail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _queues[key] = tail;
    return result.whenComplete(() {
      if (identical(_queues[key], tail)) _queues.remove(key);
    });
  }

  Future<List<GamePatchDownloadRecord>> load() => _serial(_load);

  Future<List<GamePatchDownloadRecord>> _load() async {
    if (!await file.exists()) return const [];
    final decoded = jsonDecode(await file.readAsString(encoding: utf8));
    if (decoded is! Map<String, dynamic> ||
        (decoded['version'] != 1 && decoded['version'] != 2)) {
      throw const FormatException('Invalid patch download inventory');
    }
    final records = decoded['records'];
    if (records is! List) {
      throw const FormatException('Invalid patch download inventory');
    }
    return [
      for (final value in records)
        if (value is Map<String, dynamic>)
          decoded['version'] == 1
              ? _readVersionOne(value)
              : GamePatchDownloadRecord.fromJson(value)
        else
          throw const FormatException('Invalid patch download inventory'),
    ];
  }

  // Version one used absolute paths in downloads/patches/<AppID>. Reading it
  // only projects metadata; the inventory and archive stay untouched until a
  // user performs an ordinary management operation.
  GamePatchDownloadRecord _readVersionOne(Map<String, dynamic> json) {
    final appId = json['appId'];
    final kind = GamePatchKind.values
        .where((value) => value.name == json['kind'])
        .firstOrNull;
    final suffix = json['suffix'];
    final archivePath = json['archivePath'];
    final script = json['isConfigurationScript'];
    if (appId is! int ||
        appId <= 0 ||
        kind == null ||
        suffix is! String ||
        json['id'] != '$appId:${kind.name}:$suffix' ||
        script != kind.isConfigurationScript ||
        archivePath is! String ||
        !p.isAbsolute(archivePath) ||
        !p.equals(
          p.dirname(archivePath),
          paths.file('downloads/patches/$appId'),
        )) {
      throw const FormatException('Invalid downloaded patch record');
    }
    final resource = kind.isConfigurationScript
        ? '$appId:${kind.name}'
        : '$appId:${kind.name}:$suffix';
    return GamePatchDownloadRecord.fromJson({
      ...json,
      'id': sha256
          .convert(
            utf8.encode(jsonEncode(['catalog', resource, json['archiveSha256']])),
          )
          .toString(),
      'resourceId': sha256
          .convert(utf8.encode(jsonEncode(['catalog', resource])))
          .toString(),
      'source': 'catalog',
      'name': p.basename(archivePath),
      'archiveRelativePath': p.posix.join(
        'downloads',
        'patches',
        '$appId',
        p.basename(archivePath),
      ),
      'instructions': '',
      'password': '',
    });
  }

  Future<List<GamePatchDownloadRecord>> forApp(int appId) async {
    final records = await load();
    return records.where((record) => record.appId == appId).toList()
      ..sort((a, b) => b.downloadedAt.compareTo(a.downloadedAt));
  }

  /// Commits a received file and its record under the inventory lock.
  /// Network transfers and content hashing finish before entering this lock.
  Future<GamePatchDownloadRecord> upsert(
    GamePatchDownloadRecord record, {
    File? receivedFile,
  }) => _serial(() async {
    final records = [...await _load()];
    final existing = records
        .where((value) => value.id == record.id)
        .firstOrNull;
    final saved = record.appId == null && existing?.appId != null
        ? record.bindTo(existing!.appId!)
        : record;
    if (receivedFile != null) {
      final target = File(paths.file(saved.archiveRelativePath));
      await retainPatchArchive(
        receivedFile,
        target,
        sha256Digest: saved.archiveSha256,
      );
    }
    records.removeWhere((value) => value.id == saved.id);
    records.add(saved);
    await _save(records);
    return saved;
  });

  Future<GamePatchDownloadRecord> bind(String id, int appId) =>
      _serial(() async {
        final records = [...await _load()];
        final index = records.indexWhere((value) => value.id == id);
        if (index < 0) throw StateError('Downloaded patch no longer exists');
        final bound = records[index].bindTo(appId);
        records[index] = bound;
        await _save(records);
        return bound;
      });

  Future<void> remove(String id) => _serial(() async {
    final records = [...await _load()];
    final record = records.where((value) => value.id == id).firstOrNull;
    if (record == null) return;
    records.removeWhere((value) => value.id == id);
    await _save(records);
    if (!records.any(
      (value) => value.archiveRelativePath == record.archiveRelativePath,
    )) {
      final archive = File(paths.file(record.archiveRelativePath));
      if (await archive.exists()) await archive.delete();
    }
  });

  Future<void> _save(List<GamePatchDownloadRecord> records) async {
    records.sort((a, b) => b.downloadedAt.compareTo(a.downloadedAt));
    await file.parent.create(recursive: true);
    final temporary = File(
      '${file.path}.tmp-${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      await temporary.writeAsString(
        const JsonEncoder.withIndent('  ').convert({
          'version': 2,
          'records': [for (final value in records) value.toJson()],
        }),
        encoding: utf8,
        flush: true,
      );
      await temporary.rename(file.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }
}
