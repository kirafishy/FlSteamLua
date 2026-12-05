import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_steam_lua/features/achievements/achievement_models.dart';
import 'package:fl_steam_lua/features/achievements/native_steam.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _appId = 0xf1234567;
const _firstAchievement = 'ach_初次🌟';
const _integerStat = 'score_计分';
const _floatingStat = 'ratio_倍率';

List<int> _text(String value) => [...utf8.encode(value), 0];
List<int> _field(String key, String value) => [
  1,
  ..._text(key),
  ..._text(value),
];
List<int> _object(String key, List<int> children) => [
  0,
  ..._text(key),
  ...children,
  8,
];

Uint8List _schema() => Uint8List.fromList([
  ..._object(
    '$_appId',
    _object('stats', [
      ..._object('1', [
        ..._field('type', 'INT'),
        ..._field('name', _integerStat),
      ]),
      ..._object('2', [
        ..._field('type', 'FLOAT'),
        ..._field('name', _floatingStat),
      ]),
    ]),
  ),
  8,
]);

void main() {
  final library = Platform.environment['FLSTEAMLUA_STEAM_BRIDGE_TEST_LIBRARY'];
  final Object skipReason = !Platform.isWindows
      ? 'The Steam bridge DLL fixture requires Windows x64.'
      : library == null || library.isEmpty
      ? 'Set FLSTEAMLUA_STEAM_BRIDGE_TEST_LIBRARY to the built steam_bridge_fixture.dll.'
      : false;

  group('NativeSteam public API through a real C ABI DLL', () {
    late Directory temporary;
    late Directory steam;
    late NativeSteam session;

    setUp(() async {
      temporary = await Directory.systemTemp.createTemp('steam-abi-fixture-');
      addTearDown(() => temporary.delete(recursive: true));
      steam = await Directory(p.join(temporary.path, 'Steam_测试_🚀')).create();
      final schema = File(
        p.join(
          steam.path,
          'appcache',
          'stats',
          'UserGameStatsSchema_$_appId.bin',
        ),
      );
      await schema.parent.create(recursive: true);
      await schema.writeAsBytes(_schema());
      session = NativeSteam(
        steamPath: steam.path,
        appId: _appId,
        library: library,
      );
      addTearDown(session.close);
    });

    test('passes the UTF-16 path and unsigned app id to the DLL', () {
      // The fixture accepts only this path suffix and the app ID above.
      // Failed opens also verify that sb_error(nullptr) reaches the caller.
      expect(
        () => NativeSteam(steamPath: steam.path, appId: 42, library: library),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('unsigned app id'),
          ),
        ),
      );
      expect(
        () => NativeSteam(
          steamPath: p.join(temporary.path, 'incorrect-path'),
          appId: _appId,
          library: library,
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('UTF-16 Steam path'),
          ),
        ),
      );
    });

    test('loads UTF-8 achievement text and typed statistic outputs', () async {
      final snapshot = await session.load();

      expect(snapshot.appId, _appId);
      expect(snapshot.achievements, hasLength(2));
      final first = snapshot.achievements.singleWhere(
        (achievement) => achievement.id == _firstAchievement,
      );
      expect(first.name, '初次通关 ✓');
      expect(first.description, '完成关卡 — café 🎮');
      expect(first.achieved, isFalse);
      expect(first.hidden, isFalse);
      expect(first.unlockedAt, isNull);
      final hidden = snapshot.achievements.singleWhere(
        (achievement) => achievement.id == 'ach_hidden',
      );
      expect(hidden.name, '隐藏成就');
      expect(hidden.achieved, isTrue);
      expect(hidden.hidden, isTrue);
      expect(
        hidden.unlockedAt,
        DateTime.fromMillisecondsSinceEpoch(1700000000000, isUtc: true),
      );
      final integer = snapshot.stats.singleWhere(
        (stat) => stat.id == _integerStat,
      );
      expect(integer.type, StatType.integer);
      expect(integer.value, -123456789);
      final floating = snapshot.stats.singleWhere(
        (stat) => stat.id == _floatingStat,
      );
      expect(floating.type, StatType.floating);
      expect(floating.value, -3.25);
    });

    test('saves changes and waits until native storage commits them', () async {
      await session.save(
        {_firstAchievement: true, 'ach_hidden': false},
        {_integerStat: -2147483648, _floatingStat: 1.375},
      );
      var snapshot = await session.load();

      final first = snapshot.achievements.singleWhere(
        (achievement) => achievement.id == _firstAchievement,
      );
      expect(first.achieved, isTrue);
      expect(
        first.unlockedAt,
        DateTime.fromMillisecondsSinceEpoch(1700000123000, isUtc: true),
      );
      final hidden = snapshot.achievements.singleWhere(
        (achievement) => achievement.id == 'ach_hidden',
      );
      expect(hidden.achieved, isFalse);
      expect(hidden.unlockedAt, isNull);
      expect(
        snapshot.stats.singleWhere((stat) => stat.id == _integerStat).value,
        -2147483648,
      );
      expect(
        snapshot.stats.singleWhere((stat) => stat.id == _floatingStat).value,
        1.375,
      );

      await session.save(
        {_firstAchievement: false},
        {_integerStat: 2147483647, _floatingStat: -7.5},
      );
      snapshot = await session.load();
      expect(
        snapshot.achievements
            .singleWhere((achievement) => achievement.id == _firstAchievement)
            .achieved,
        isFalse,
      );
      expect(
        snapshot.stats.singleWhere((stat) => stat.id == _integerStat).value,
        2147483647,
      );
      expect(
        snapshot.stats.singleWhere((stat) => stat.id == _floatingStat).value,
        -7.5,
      );
    });

    test(
      'returns binary ticket buffers and the exact 64-bit Steam ID',
      () async {
        final tickets = await session.tickets();

        expect(tickets.appId, _appId);
        expect(tickets.steamId, '76561198012345678');
        expect(base64Decode(tickets.appTicketBase64), [
          0x00,
          0x41,
          0x80,
          0xff,
          0x10,
          0x00,
        ]);
        expect(base64Decode(tickets.encryptedTicketBase64), [
          0xde,
          0xad,
          0x00,
          0xbe,
          0xef,
          0x80,
          0xff,
          0x00,
        ]);
      },
    );

    test('close releases the native session and can be called twice', () async {
      session.close();
      session.close();
      final reopened = NativeSteam(
        steamPath: steam.path,
        appId: _appId,
        library: library,
      );
      try {
        final snapshot = await reopened.load();
        expect(snapshot.achievements, hasLength(2));
        expect(
          snapshot.stats.singleWhere((stat) => stat.id == _integerStat).value,
          -123456789,
        );
      } finally {
        reopened.close();
      }
    });
  }, skip: skipReason);
}
