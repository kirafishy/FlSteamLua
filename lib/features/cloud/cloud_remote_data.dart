import 'dart:convert';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../core/task_center.dart';
import 'cloud_models.dart';
import 'remote/remote_store.dart';

typedef CloudStoreResolver = Future<RemoteStore> Function(String id);
typedef CloudTargetResolver = Future<CloudTarget> Function(String id);

DateTime? cloudRepositoryModifiedAt(List<int> bytes, String metadataName) {
  final dynamic document;
  try {
    document = jsonDecode(utf8.decode(bytes));
  } on FormatException {
    return null;
  }
  if (document is! Map) return null;
  final Object? files = switch (metadataName) {
    'state.cloudredirect' => document['files'],
    'manifest.cloudredirect' || 'manifest.dat' => document,
    _ => null,
  };
  if (files is! Map) return null;

  DateTime? latest;
  for (final value in files.values) {
    if (value is! Map) continue;
    final timestamp = value['ts'];
    if (timestamp is! num ||
        !timestamp.isFinite ||
        timestamp <= 0 ||
        timestamp > 8640000000000 ||
        timestamp != timestamp.toInt()) {
      continue;
    }
    final modifiedAt = DateTime.fromMillisecondsSinceEpoch(
      timestamp.toInt() * 1000,
      isUtc: true,
    );
    if (latest == null || modifiedAt.isAfter(latest)) latest = modifiedAt;
  }
  return latest;
}

class CloudRemoteGame {
  const CloudRemoteGame(this.accountId, this.appId);
  final String accountId;
  final int appId;
  String get path => '$accountId/$appId';
}

/// A complete recursive inventory. Providers must finish pagination before
/// returning a list; a read failure aborts the migration preview.
Future<List<RemoteEntry>> cloudRemoteInventory(
  RemoteStore store,
  String root, {
  TaskContext? context,
}) async {
  final files = <String, RemoteEntry>{};
  final directories = <String>{};
  final pending = [root];
  while (pending.isNotEmpty) {
    context?.checkCancelled();
    final parent = pending.removeLast();
    if (!directories.add(parent)) {
      throw const FormatException('Duplicate remote directory');
    }
    for (final entry in await store.list(parent)) {
      final path = entry.path;
      if (normalizeRemotePath(path) != path ||
          path.startsWith('/') ||
          (parent.isNotEmpty && !path.startsWith('$parent/')) ||
          p.posix.dirname(path) != (parent.isEmpty ? '.' : parent) ||
          path.contains(':') ||
          entry.size < 0) {
        throw const FormatException('Invalid remote inventory path');
      }
      if (entry.isDirectory) {
        pending.add(path);
      } else if (files.containsKey(path)) {
        throw const FormatException('Duplicate remote file');
      } else {
        files[path] = entry;
      }
    }
  }
  return files.values.toList()..sort((a, b) => a.path.compareTo(b.path));
}

Future<String> cloudBytesDigest(List<int> bytes) =>
    Isolate.run(() => sha256.convert(bytes).toString());

class CloudRemoteStat {
  const CloudRemoteStat(this.id, this.value);
  final int id;
  final num value;
}

class CloudRemoteAchievement {
  const CloudRemoteAchievement({
    required this.statId,
    required this.bit,
    required this.name,
    required this.unlocked,
    required this.unlockTime,
  });
  final int statId, bit, unlockTime;
  final String name;
  final bool unlocked;
}

class CloudRemoteStats {
  const CloudRemoteStats({
    required this.game,
    required this.minutesForever,
    required this.minutesTwoWeeks,
    required this.lastPlayed,
    required this.stats,
    required this.achievements,
  });
  final CloudRemoteGame game;
  final int minutesForever, minutesTwoWeeks, lastPlayed;
  final List<CloudRemoteStat> stats;
  final List<CloudRemoteAchievement> achievements;

  static List<CloudRemoteStats> parse(String text) {
    final document = jsonDecode(text);
    if (document is! Map ||
        document['success'] != true ||
        document['apps'] is! List) {
      throw const FormatException('Invalid native cloud stats result');
    }
    final result = <CloudRemoteStats>[];
    for (final raw in document['apps'] as List) {
      if (raw is! Map ||
          raw['account_id'] is! String ||
          raw['app_id'] is! String ||
          raw['content'] is! String ||
          !RegExp(r'^[0-9]+$').hasMatch(raw['account_id'] as String) ||
          int.tryParse(raw['app_id'] as String) == null) {
        throw const FormatException('Invalid native cloud stats record');
      }
      final value = jsonDecode(raw['content'] as String);
      if (value is! Map ||
          value['stats'] is! List ||
          value['achievements'] is! List ||
          value['playtime'] is! Map) {
        throw const FormatException('Invalid cloud stats document');
      }
      final stats = <CloudRemoteStat>[];
      for (final stat in value['stats'] as List) {
        if (stat is! Map || stat['id'] is! int || stat['value'] is! num) {
          throw const FormatException('Invalid cloud statistic');
        }
        stats.add(CloudRemoteStat(stat['id'] as int, stat['value'] as num));
      }
      final achievements = <CloudRemoteAchievement>[];
      for (final block in value['achievements'] as List) {
        if (block is! Map ||
            block['stat_id'] is! int ||
            block['bits'] is! int ||
            block['unlock_times'] is! List) {
          throw const FormatException('Invalid cloud achievement');
        }
        final times = block['unlock_times'] as List;
        final names = block['names'] as List? ?? const [];
        if (times.length > 32 ||
            times.any((v) => v is! int) ||
            names.length > 32 ||
            names.any((v) => v is! String)) {
          throw const FormatException('Invalid cloud achievement block');
        }
        for (var bit = 0; bit < 32; bit++) {
          final name = bit < names.length ? names[bit] as String : '';
          final unlocked = ((block['bits'] as int) & (1 << bit)) != 0;
          final time = bit < times.length ? times[bit] as int : 0;
          if (name.isEmpty && !unlocked && time == 0) continue;
          achievements.add(
            CloudRemoteAchievement(
              statId: block['stat_id'] as int,
              bit: bit,
              name: name,
              unlocked: unlocked,
              unlockTime: time,
            ),
          );
        }
      }
      final playtime = value['playtime'] as Map;
      int readInt(String key) {
        final number = playtime[key] ?? 0;
        if (number is! int || number < 0) {
          throw const FormatException('Invalid cloud playtime');
        }
        return number;
      }

      result.add(
        CloudRemoteStats(
          game: CloudRemoteGame(
            raw['account_id'] as String,
            int.parse(raw['app_id'] as String),
          ),
          minutesForever: readInt('minutes_forever'),
          minutesTwoWeeks: readInt('minutes_2weeks'),
          lastPlayed: readInt('last_played'),
          stats: stats,
          achievements: achievements,
        ),
      );
    }
    return result..sort((a, b) => a.game.path.compareTo(b.game.path));
  }
}
