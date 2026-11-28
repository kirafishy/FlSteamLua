import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/features/achievements/achievement_models.dart';
import 'package:fl_steam_lua/features/achievements/achievement_service.dart';
import 'package:fl_steam_lua/features/achievements/worker_session.dart';
import 'package:fl_steam_lua/features/achievements/local_achievement_session.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeWorker implements AchievementWorkerSession {
  FakeWorker(this.appId);
  final int appId;
  bool achieved = false;
  int score = 10;
  bool failSave = false;
  bool ignoreSave = false;
  bool closed = false;
  int saves = 0;

  @override
  Future<AchievementSnapshot> load() async => AchievementSnapshot(
    appId: appId,
    achievements: [Achievement(id: 'first', name: 'First', achieved: achieved)],
    stats: [
      GameStat(
        id: 'score',
        name: 'Score',
        type: StatType.integer,
        value: score,
        minimum: 0,
        maximum: 100,
      ),
    ],
  );
  @override
  Future<void> save(
    Map<String, bool> achievements,
    Map<String, num> stats,
  ) async {
    saves++;
    if (failSave) throw StateError('Steam rejected the update');
    if (ignoreSave) return;
    achieved = achievements['first'] ?? achieved;
    score = stats['score']?.toInt() ?? score;
  }

  @override
  Future<void> close() async {
    closed = true;
  }

  @override
  Future<SteamTickets> tickets() async => SteamTickets(
    appId: appId,
    steamId: '42',
    appTicketBase64: 'YQ==',
    encryptedTicketBase64: 'Yg==',
  );
}

void main() {
  const firstGame = GameEntry(appId: 10, name: 'One');
  const secondGame = GameEntry(appId: 20, name: 'Two');
  late List<FakeWorker> workers;
  late AchievementService service;
  setUp(() {
    workers = [];
    service = AchievementService(
      sessionFactory: (appId, path) async {
        final worker = FakeWorker(appId);
        workers.add(worker);
        return worker;
      },
    );
  });
  tearDown(() async {
    await service.close();
    service.dispose();
  });

  test('changes remain pending until saved and confirmed', () async {
    await service.load(firstGame, steamPath: 'test');
    service.setAchievement('first', true);
    service.setStat('score', 22);
    expect(service.data!.achievements.single.achieved, false);
    expect(workers.single.saves, 0);
    await service.save();
    expect(service.hasChanges, false);
    expect(service.data!.achievements.single.achieved, true);
    expect(service.data!.stats.single.value, 22);
  });

  test('toggling back removes pending state', () async {
    await service.load(firstGame, steamPath: 'test');
    service.setAchievement('first', true);
    service.setAchievement('first', false);
    service.setStat('score', 20);
    service.setStat('score', 10);
    expect(service.hasChanges, false);
    await service.save();
    expect(workers.single.saves, 0);
  });

  test('failed save preserves pending changes and exposes failure', () async {
    await service.load(firstGame, steamPath: 'test');
    service.setAchievement('first', true);
    workers.single.failSave = true;
    await expectLater(service.save(), throwsStateError);
    expect(service.pending, {'first': true});
    expect(service.error, isA<StateError>());
    expect(service.isSaving, false);
  });

  test('a successful enqueue without confirmed data is not success', () async {
    await service.load(firstGame, steamPath: 'test');
    service.setAchievement('first', true);
    workers.single.ignoreSave = true;
    await expectLater(service.save(), throwsStateError);
    expect(service.pending, {'first': true});
  });

  test('switching app closes old worker and scopes data by app ID', () async {
    await service.load(firstGame, steamPath: 'test');
    await service.load(secondGame, steamPath: 'test');
    expect(workers.first.closed, true);
    expect(service.data!.appId, 20);
    expect(workers.length, 2);
  });

  test('rejects invalid stat values before worker mutation', () async {
    await service.load(firstGame, steamPath: 'test');
    for (final value in [double.nan, double.infinity, -1, 101, 12.5]) {
      expect(() => service.setStat('score', value), throwsArgumentError);
    }
    expect(() => service.setAchievement('unknown', true), throwsArgumentError);
    expect(workers.single.saves, 0);
  });

  test(
    'ticket extraction uses isolated session and always closes it',
    () async {
      final tickets = await service.extractTickets(
        appId: 20,
        steamPath: 'test',
      );
      expect(tickets.appId, 20);
      expect(workers.single.closed, true);
      expect(service.game, isNull);
    },
  );

  test('online mode rejects manual unlock time changes', () async {
    await service.load(firstGame, steamPath: 'test');
    service.setAchievement('first', true);
    expect(
      () => service.setAchievementTime('first', DateTime.utc(2025)),
      throwsStateError,
    );
    expect(workers.single.saves, 0);
  });

  group('offline editing', () {
    late Directory directory;
    late File cache;
    setUp(() async {
      directory = await Directory.systemTemp.createTemp('achievement-service-');
      final stats = await Directory(
        '${directory.path}/appcache/stats',
      ).create(recursive: true);
      await File('${stats.path}/UserGameStatsSchema_10.bin').writeAsBytes([
        ..._object(
          '10',
          _object(
            'stats',
            _object('5', [
              ..._string('type', 'ACHIEVEMENTS'),
              ..._object(
                'bits',
                _object('0', [
                  ..._string('name', 'first'),
                  ..._object(
                    'display',
                    _object('name', [
                      ..._string('english', 'First'),
                      ..._string('schinese', '首个成就'),
                    ]),
                  ),
                ]),
              ),
            ]),
          ),
        ),
        8,
      ]);
      cache = File('${stats.path}/UserGameStats_42_10.bin');
      await cache.writeAsBytes(_cacheBytes(mask: 1));
      service.dispose();
      service = AchievementService(
        sessionFactory: (appId, path) async {
          final worker = FakeWorker(appId);
          workers.add(worker);
          return worker;
        },
        accountReader: () async => const [
          SteamLocalAccount(
            steamId: '76561197960265771',
            accountName: 'second',
            personaName: 'Second',
          ),
          SteamLocalAccount(
            steamId: '76561197960265770',
            accountName: 'first',
            personaName: 'First',
            mostRecent: true,
          ),
        ],
      );
    });
    tearDown(() async => directory.delete(recursive: true));

    Future<void> load({String? accountId}) => service.load(
      firstGame,
      steamPath: directory.path,
      mode: AchievementEditMode.offline,
      accountId: accountId,
      language: 'schinese',
    );

    test(
      'switch closes online worker and offline save keeps account and locale',
      () async {
        await service.load(firstGame, steamPath: directory.path);
        await load();
        expect(workers.single.closed, isTrue);
        expect(service.accountId, '42');
        expect(service.data!.achievements.single.name, '首个成就');
        service.setAchievement('first', false);
        await service.save();
        await service.reload();
        expect(service.mode, AchievementEditMode.offline);
        expect(service.accountId, '42');
        expect(service.data!.achievements.single.name, '首个成就');
        expect(service.data!.achievements.single.achieved, isFalse);
        expect(workers.single.saves, 0);
        await service.load(
          firstGame,
          steamPath: directory.path,
          mode: AchievementEditMode.online,
        );
        expect(workers, hasLength(2));
      },
    );

    test(
      'time-only changes survive same-state batch actions and save',
      () async {
        await load();
        final time = DateTime.utc(2040, 2, 3, 4, 5, 6);
        service.setAchievementTime('first', time);
        service.setAchievement('first', true);
        expect(service.changeCount, 1);
        expect(service.pending, isEmpty);
        expect(service.pendingTimes, {'first': time});
        await service.save();
        expect(service.data!.achievements.single.unlockedAt, time);
        expect(service.hasChanges, isFalse);
        service.setAchievementTime('first', null);
        await service.save();
        expect(service.data!.achievements.single.unlockedAt, isNull);
        expect(service.data!.achievements.single.achieved, isTrue);
      },
    );

    test(
      'new unlock records a second-precision time and confirms successfully',
      () async {
        await cache.writeAsBytes(_cacheBytes(mask: 0));
        await load();
        service.setAchievement('first', true);
        final time = service.pendingTimes['first']!;
        expect(time.millisecond, 0);
        expect(service.changeCount, 1);
        await service.save();
        expect(service.data!.achievements.single.unlockedAt, time);
        expect(service.hasChanges, isFalse);
      },
    );

    test('unknown explicit lock creates only chosen account on save', () async {
      final original = await cache.readAsBytes();
      await load(accountId: '43');
      final other = File('${cache.parent.path}/UserGameStats_43_10.bin');
      expect(service.data!.achievements.single.stateKnown, isFalse);
      expect(await other.exists(), isFalse);
      service.setAchievement('first', false);
      expect(service.hasChanges, isTrue);
      expect(await other.exists(), isFalse);
      await service.save();
      expect(service.data!.achievements.single.stateKnown, isTrue);
      expect(service.data!.achievements.single.achieved, isFalse);
      expect(await cache.readAsBytes(), original);
      expect(workers, isEmpty);
    });

    test(
      'unknown lock then unlock assigns time and explicit clear is retained',
      () async {
        await load(accountId: '43');
        service.setAchievement('first', false);
        service.setAchievement('first', true);
        expect(service.pendingTimes['first'], isNotNull);
        service.setAchievementTime('first', null);
        await service.save();
        expect(service.data!.achievements.single.achieved, isTrue);
        expect(service.data!.achievements.single.unlockedAt, isNull);
      },
    );

    test(
      'external cache changes reject save and retain the edit draft',
      () async {
        await load();
        service.setAchievement('first', false);
        final changed = [...await cache.readAsBytes(), 0xaa];
        await cache.writeAsBytes(changed);
        await expectLater(
          service.save(),
          throwsA(isA<LocalAchievementFilesChanged>()),
        );
        expect(service.pending, {'first': false});
        expect(service.isSaving, isFalse);
        expect(await cache.readAsBytes(), changed);
      },
    );
  });
}

List<int> _text(String value) => [...utf8.encode(value), 0];
List<int> _string(String key, String value) => [
  1,
  ..._text(key),
  ..._text(value),
];
List<int> _object(String key, List<int> fields) => [
  0,
  ..._text(key),
  ...fields,
  8,
];
List<int> _integer(String key, int value) => [
  2,
  ..._text(key),
  ...(ByteData(4)..setInt32(0, value, Endian.little)).buffer.asUint8List(),
];
List<int> _cacheBytes({required int mask}) => [
  ..._object('cache', [
    ..._integer('crc', 0),
    ..._integer('PendingChanges', 0),
    ..._object('5', [
      ..._integer('data', mask),
      if (mask != 0) ..._object('AchievementTimes', _integer('0', 1700000000)),
    ]),
  ]),
  8,
];
