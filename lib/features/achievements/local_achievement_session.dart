import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'achievement_models.dart';
import 'binary_stats_document.dart';
import 'binary_stats_schema.dart';

typedef LocalAchievementSessionFactory =
    LocalAchievementSession Function({
      required int appId,
      required String steamPath,
      required String accountId,
      String language,
    });

class LocalAchievementFilesChanged implements Exception {
  const LocalAchievementFilesChanged();
}

class LocalAchievementSession {
  LocalAchievementSession({
    required this.appId,
    required String steamPath,
    required this.accountId,
    this.language = 'english',
    Future<void> Function(File temporary, File destination)? fileReplacer,
  }) : steamPath = p.normalize(p.absolute(steamPath)),
       _replaceFile = fileReplacer ?? _rename {
    final account = int.tryParse(accountId);
    if (appId <= 0 ||
        appId > 0xffffffff ||
        !RegExp(r'^[1-9][0-9]*$').hasMatch(accountId) ||
        account == null ||
        account > 0xffffffff ||
        steamPath.trim().isEmpty) {
      throw ArgumentError(
        'A Steam path, AppID and decimal AccountID are required',
      );
    }
  }

  final int appId;
  final String steamPath, accountId, language;
  final Future<void> Function(File temporary, File destination) _replaceFile;
  _Loaded? _loaded;
  bool _saving = false;
  static int _sequence = 0;
  static Future<void> _rename(File temporary, File destination) async {
    await temporary.rename(destination.path);
  }

  String get _directory => p.join(steamPath, 'appcache', 'stats');
  File get _schemaFile =>
      File(p.join(_directory, 'UserGameStatsSchema_$appId.bin'));
  File get _cacheFile =>
      File(p.join(_directory, 'UserGameStats_${accountId}_$appId.bin'));

  Future<AchievementSnapshot> load() async {
    if (_saving) throw StateError('An achievement save is running');
    final schema = await _readFile(_schemaFile, required: true);
    final cache = await _readFile(_cacheFile);
    final id = appId, locale = language;
    final loaded = await Isolate.run(() => _decode(id, locale, schema!, cache));
    _loaded = loaded;
    return loaded.snapshot;
  }

  Future<void> save(
    Map<String, bool> achievements,
    Map<String, num> stats,
    Map<String, DateTime?> unlockTimes,
  ) async {
    final loaded = _loaded;
    if (loaded == null) {
      throw StateError('Load the achievement files before saving');
    }
    if (_saving) throw StateError('An achievement save is already running');
    if (achievements.isEmpty && stats.isEmpty && unlockTimes.isEmpty) return;
    _saving = true;
    File? temporary;
    try {
      final schema = await _readFile(_schemaFile, required: true);
      final cache = await _readFile(_cacheFile);
      final changes = Map<String, bool>.of(achievements);
      final statChanges = Map<String, num>.of(stats);
      final times = Map<String, DateTime?>.of(unlockTimes);
      final bytes = await Isolate.run(() {
        if (_digest(schema) != loaded.schemaDigest ||
            _digest(cache) != loaded.cacheDigest) {
          throw const LocalAchievementFilesChanged();
        }
        return _edit(loaded, changes, statChanges, times);
      });
      await _cacheFile.parent.create(recursive: true);
      temporary = File('${_cacheFile.path}.flsteamlua-$pid-${_sequence++}.tmp');
      await temporary.create(exclusive: true);
      await temporary.writeAsBytes(bytes, flush: true);
      final latestSchema = await _readFile(_schemaFile, required: true);
      final latestCache = await _readFile(_cacheFile);
      final unchanged = await Isolate.run(
        () =>
            _digest(latestSchema) == loaded.schemaDigest &&
            _digest(latestCache) == loaded.cacheDigest,
      );
      if (!unchanged) throw const LocalAchievementFilesChanged();
      await _replaceFile(temporary, _cacheFile);
      final id = appId, locale = language;
      _loaded = await Isolate.run(() => _decode(id, locale, schema!, bytes));
    } finally {
      if (temporary != null && await temporary.exists()) {
        await temporary.delete();
      }
      _saving = false;
    }
  }

  Future<Uint8List?> _readFile(File file, {bool required = false}) async {
    var current = steamPath;
    for (final segment in [
      '',
      ...p.split(p.relative(file.path, from: steamPath)),
    ]) {
      if (segment.isNotEmpty) current = p.join(current, segment);
      if (await FileSystemEntity.type(current, followLinks: false) ==
          FileSystemEntityType.link) {
        throw FileSystemException(
          'Achievement files must not use symbolic links',
          current,
        );
      }
    }
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound && !required) return null;
    if (type != FileSystemEntityType.file) {
      throw FileSystemException('Achievement file is unavailable', file.path);
    }
    if (await file.length() > 64 * 1024 * 1024) {
      throw const FormatException('Achievement file exceeds the size limit');
    }
    return file.readAsBytes();
  }
}

String? _digest(Uint8List? bytes) =>
    bytes == null ? null : sha256.convert(bytes).toString();

class _AchievementDefinition {
  const _AchievementDefinition(this.group, this.bit, this.value);
  final String group;
  final int bit;
  final Achievement value;
}

class _StatDefinition {
  const _StatDefinition(this.group, this.value, this.averageRate);
  final String group;
  final GameStat value;
  final bool averageRate;
}

class _Loaded {
  const _Loaded(
    this.schemaDigest,
    this.cacheDigest,
    this.document,
    this.achievements,
    this.stats,
    this.snapshot,
  );
  final String? schemaDigest, cacheDigest;
  final BinaryStatsDocument document;
  final Map<String, _AchievementDefinition> achievements;
  final Map<String, _StatDefinition> stats;
  final AchievementSnapshot snapshot;
}

_Loaded _decode(
  int appId,
  String language,
  Uint8List schemaBytes,
  Uint8List? cacheBytes,
) {
  final schema = BinaryStatsSchema.decode(schemaBytes);
  if (schema.root['$appId'] is! Map) {
    throw const FormatException('Achievement schema belongs to another game');
  }
  final document = cacheBytes == null
      ? BinaryStatsDocument(
          BinaryStatsNode.object('', [
            BinaryStatsNode.object('cache', [
              BinaryStatsNode.integer('crc', 0),
              BinaryStatsNode.integer('PendingChanges', 0),
            ]),
          ]),
        )
      : BinaryStatsDocument.decode(cacheBytes);
  final cache = document.root.field('cache');
  if (cache == null || cache.type != 0) {
    throw const FormatException('Achievement file has no cache object');
  }
  final achievements = <String, _AchievementDefinition>{};
  final stats = <String, _StatDefinition>{};
  for (final group in schema.stats(appId).entries) {
    if (group.value is! Map) continue;
    final definition = Map<String, dynamic>.from(group.value as Map);
    final type = '${definition['type_int'] ?? definition['type']}'
        .toLowerCase();
    final cached = cache.field(group.key);
    if (cached != null && cached.type != 0) {
      throw const FormatException('Achievement group is not an object');
    }
    final data = cached?.field('data');
    if (['4', '5', 'achievements', 'groupachievements'].contains(type)) {
      final mask = _mask(data);
      final bits = definition['bits'];
      if (bits is! Map) continue;
      final times = cached?.field('AchievementTimes');
      if (times != null && times.type != 0) {
        throw const FormatException('Achievement times is not an object');
      }
      for (final bitEntry in bits.entries) {
        if (bitEntry.value is! Map) continue;
        final bit = int.tryParse(bitEntry.key.toString());
        if (bit == null || bit < 0 || bit > 31) {
          throw const FormatException(
            'Achievement bit is outside the 32-bit mask',
          );
        }
        final value = Map<String, dynamic>.from(bitEntry.value as Map);
        final id = value['name'];
        if (id is! String || id.isEmpty) continue;
        if (achievements.containsKey(id)) {
          throw const FormatException('Duplicate achievement name');
        }
        final display = value['display'] is Map
            ? value['display'] as Map
            : const <String, dynamic>{};
        // AchievementTimes stores a Steam uint32. Type 2 is physically a
        // signed int32, so values after 2038 arrive as negative bit patterns.
        final timestamp = _uint32(times?.field('$bit'));
        final achieved = mask != null && (mask & (1 << bit)) != 0;
        final permission =
            (_number(value['permission'])?.toInt() ?? 0) |
            (data != null && mask == null ? 3 : 0);
        final item = Achievement(
          id: id,
          name: BinaryStatsSchema.localized(display['name'], language, id),
          description: BinaryStatsSchema.localized(
            display['desc'],
            language,
            '',
          ),
          achieved: achieved,
          stateKnown: mask != null,
          hidden: '${display['hidden'] ?? value['hidden']}' == '1',
          permission: permission,
          unlockedAt:
              achieved &&
                  timestamp != null &&
                  timestamp > 0 &&
                  timestamp <= 0xffffffff
              ? DateTime.fromMillisecondsSinceEpoch(
                  timestamp * 1000,
                  isUtc: true,
                )
              : null,
          iconUrl: BinaryStatsSchema.iconUrl(appId, display['icon']),
          lockedIconUrl: BinaryStatsSchema.iconUrl(appId, display['icon_gray']),
        );
        achievements[id] = _AchievementDefinition(group.key, bit, item);
      }
    } else if ([
      '1',
      '2',
      '3',
      'int',
      'integer',
      'float',
      'avgrate',
      'averagerate',
    ].contains(type)) {
      final id = definition['name'];
      if (id is! String || id.isEmpty) continue;
      if (stats.containsKey(id)) {
        throw const FormatException('Duplicate statistic name');
      }
      final integer = ['1', 'int', 'integer'].contains(type);
      final average = ['3', 'avgrate', 'averagerate'].contains(type);
      final current = average
          ? null
          : integer
          ? _integer(data)
          : _float(data);
      final supported =
          data == null ||
          (integer ? data.isInteger : data.type == 2 || data.type == 3);
      final item = GameStat(
        id: id,
        name: BinaryStatsSchema.localized(definition['display'], language, id),
        type: integer ? StatType.integer : StatType.floating,
        value: current ?? 0,
        valueKnown: current != null,
        permission:
            (_number(definition['permission'])?.toInt() ?? 0) |
            (average || !supported ? 3 : 0),
        minimum: _number(definition['min']),
        maximum: _number(definition['max']),
      );
      stats[id] = _StatDefinition(group.key, item, average);
    }
  }
  return _Loaded(
    _digest(schemaBytes),
    _digest(cacheBytes),
    document,
    achievements,
    stats,
    AchievementSnapshot(
      appId: appId,
      achievements: achievements.values.map((e) => e.value).toList(),
      stats: stats.values.map((e) => e.value).toList(),
    ),
  );
}

num? _number(dynamic value) => value is num ? value : num.tryParse('$value');

int? _integer(BinaryStatsNode? node) {
  if (node == null || !node.isInteger) return null;
  final value = node.value;
  if (value is int) return value;
  if (value is BigInt && value <= BigInt.from(0x7fffffffffffffff)) {
    return value.toInt();
  }
  return null;
}

int? _uint32(BinaryStatsNode? node) {
  if (node == null || !node.isInteger) return null;
  final value = node.value;
  if (value is BigInt) {
    return value >= BigInt.zero && value <= BigInt.from(0xffffffff)
        ? value.toInt()
        : null;
  }
  if (value is! int) return null;
  if (node.type == 2) {
    return value >= -0x80000000 && value <= 0x7fffffff
        ? value & 0xffffffff
        : null;
  }
  return value >= 0 && value <= 0xffffffff ? value : null;
}

int? _mask(BinaryStatsNode? node) {
  final value = _integer(node);
  if (value == null || value < -0x80000000 || value > 0xffffffff) return null;
  return value & 0xffffffff;
}

double? _float(BinaryStatsNode? node) {
  if (node == null) return null;
  final value = node.type == 3
      ? node.value as double
      : node.type == 2
      ? (ByteData(4)..setInt32(0, node.value as int, Endian.little)).getFloat32(
          0,
          Endian.little,
        )
      : null;
  return value?.isFinite == true ? value : null;
}

Uint8List _edit(
  _Loaded loaded,
  Map<String, bool> achievements,
  Map<String, num> stats,
  Map<String, DateTime?> unlockTimes,
) {
  var cache = loaded.document.root.field('cache')!;
  for (final id in {...achievements.keys, ...unlockTimes.keys}) {
    final definition = loaded.achievements[id];
    if (definition == null) {
      throw ArgumentError.value(id, 'id', 'Unknown achievement');
    }
    if ((definition.value.permission & 3) != 0) {
      throw StateError('This achievement is read-only');
    }
    var group =
        cache.field(definition.group) ??
        BinaryStatsNode.object(definition.group);
    final data = group.field('data');
    final mask = _mask(data);
    if (data != null && mask == null) {
      throw const FormatException('Unsupported achievement mask encoding');
    }
    var updatedMask = mask ?? 0;
    if (achievements.containsKey(id)) {
      final bit = 1 << definition.bit;
      updatedMask = achievements[id]! ? updatedMask | bit : updatedMask & ~bit;
      if (updatedMask != mask) {
        final type = data?.type ?? 2;
        group = group.withField(
          'data',
          BinaryStatsNode.integer(
            'data',
            type == 2 ? updatedMask.toSigned(32) : updatedMask,
            type: type,
          ),
        );
      }
    }
    if (unlockTimes.containsKey(id) || achievements[id] == false) {
      final time = achievements[id] == false ? null : unlockTimes[id];
      if (time != null && (updatedMask & (1 << definition.bit)) == 0) {
        throw ArgumentError('A locked achievement cannot have an unlock time');
      }
      final seconds = time == null ? null : time.millisecondsSinceEpoch ~/ 1000;
      if (seconds != null && (seconds < 1 || seconds > 0xffffffff)) {
        throw ArgumentError(
          'Unlock time is outside the supported timestamp range',
        );
      }
      final oldTimes = group.field('AchievementTimes');
      if (oldTimes != null || seconds != null) {
        var times = oldTimes ?? BinaryStatsNode.object('AchievementTimes');
        final existing = times.field('${definition.bit}');
        if (existing != null && !existing.isInteger) {
          throw const FormatException('Unsupported unlock time encoding');
        }
        final encodedSeconds = (existing?.type ?? 2) == 2
            ? seconds?.toSigned(32)
            : seconds;
        times = times.withField(
          '${definition.bit}',
          seconds == null
              ? null
              : BinaryStatsNode.integer(
                  '${definition.bit}',
                  encodedSeconds!,
                  type: existing?.type ?? 2,
                ),
        );
        group = group.withField('AchievementTimes', times);
      }
    }
    cache = cache.withField(definition.group, group);
  }
  for (final change in stats.entries) {
    final definition = loaded.stats[change.key];
    if (definition == null) {
      throw ArgumentError.value(change.key, 'id', 'Unknown statistic');
    }
    final item = definition.value, value = change.value;
    if (definition.averageRate || (item.permission & 3) != 0) {
      throw StateError('This statistic is read-only');
    }
    if (!value.isFinite ||
        (item.minimum != null && value < item.minimum!) ||
        (item.maximum != null && value > item.maximum!)) {
      throw ArgumentError('Statistic is outside its range');
    }
    var group =
        cache.field(definition.group) ??
        BinaryStatsNode.object(definition.group);
    final current = group.field('data');
    BinaryStatsNode updated;
    if (item.type == StatType.integer) {
      if (value != value.round() ||
          value < -0x80000000 ||
          value > 0x7fffffff ||
          current != null && !current.isInteger) {
        throw ArgumentError('Invalid integer statistic');
      }
      if (current?.type == 7 && value < 0) {
        throw ArgumentError('Unsigned statistic cannot be negative');
      }
      updated = BinaryStatsNode.integer(
        'data',
        value.toInt(),
        type: current?.type ?? 2,
      );
    } else {
      if (value.abs() > 3.4028234663852886e38 ||
          current != null && current.type != 2 && current.type != 3) {
        throw ArgumentError('Invalid floating statistic');
      }
      updated = current?.type == 3
          ? BinaryStatsNode.floating('data', value.toDouble())
          : BinaryStatsNode.integer(
              'data',
              (ByteData(4)..setFloat32(0, value.toDouble(), Endian.little))
                  .getInt32(0, Endian.little),
            );
    }
    group = group.withField('data', updated);
    cache = cache.withField(definition.group, group);
  }
  return loaded.document
      .withRoot(loaded.document.root.withField('cache', cache))
      .encode();
}
