import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_steam_lua/features/achievements/binary_stats_document.dart';
import 'package:fl_steam_lua/features/achievements/local_achievement_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

List<int> _text(String text) => [...utf8.encode(text), 0];
List<int> _string(String key, String value) => [
  1,
  ..._text(key),
  ..._text(value),
];
List<int> _object(String key, List<int> values, {int end = 8}) => [
  0,
  ..._text(key),
  ...values,
  end,
];
List<int> _integer(String key, int value, {int type = 2}) {
  final bytes = ByteData(type == 7 || type == 10 ? 8 : 4);
  switch (type) {
    case 2:
      bytes.setInt32(0, value, Endian.little);
    case 7:
      bytes.setUint64(0, value, Endian.little);
    case 10:
      bytes.setInt64(0, value, Endian.little);
    default:
      bytes.setUint32(0, value, Endian.little);
  }
  return [type, ..._text(key), ...bytes.buffer.asUint8List()];
}

List<int> _float(String key, double value) => [
  3,
  ..._text(key),
  ...(ByteData(4)..setFloat32(0, value, Endian.little)).buffer.asUint8List(),
];
int _floatBits(double value) => (ByteData(
  4,
)..setFloat32(0, value, Endian.little)).getInt32(0, Endian.little);

Uint8List _schema() => Uint8List.fromList([
  ..._object(
    '10',
    _object('stats', [
      ..._object('5', [
        ..._string('type', 'ACHIEVEMENTS'),
        ..._object('bits', [
          for (final bit in [0, 1, 31])
            ..._object('$bit', [
              ..._string('name', 'a$bit'),
              ..._object('display', [
                ..._object('name', [
                  ..._string('english', 'Achievement $bit'),
                  ..._string('schinese', '成就 $bit'),
                ]),
                ..._string('desc', 'Description'),
                ..._string('icon', 'image.jpg'),
                ..._string('icon_gray', 'gray.jpg'),
              ]),
            ]),
        ]),
      ]),
      ..._object('6', [
        ..._string('type', 'GROUPACHIEVEMENTS'),
        ..._object('bits', _object('3', [..._string('name', 'missing')])),
      ]),
      ..._object('7', [
        ..._string('type', 'INT'),
        ..._string('name', 'score'),
        ..._integer('min', -100),
        ..._integer('max', 100),
      ]),
      ..._object('8', [
        ..._string('type', 'FLOAT'),
        ..._string('name', 'ratio'),
      ]),
      ..._object('9', [
        ..._string('type', 'AVGRATE'),
        ..._string('name', 'rate'),
      ]),
      ..._object('10', [
        ..._string('type', 'FLOAT'),
        ..._string('name', 'nativeFloat'),
      ]),
    ]),
  ),
  8,
]);

Uint8List _cache({int mask = 1, bool times = true}) => Uint8List.fromList([
  ..._object('cache', [
    ..._integer('crc', 1234567, type: 7),
    ..._integer('PendingChanges', 77),
    ..._object('5', [
      ..._integer('data', mask),
      if (times)
        ..._object('AchievementTimes', [
          ..._integer('0', 1700000000, type: 7),
          ..._integer('30', 1600000000),
        ], end: 11),
      ..._string('unknown_group_field', 'keep'),
    ], end: 11),
    ..._object('7', _integer('data', 22, type: 10)),
    ..._object('8', _integer('data', _floatBits(0.75))),
    ..._object('9', [..._integer('data', 123), ..._float('denominator', 5.5)]),
    ..._object('10', _float('data', 1.25)),
    ..._object('opaque', [
      ..._integer('pointer', 0xfedcba98, type: 4),
      ..._integer('color', 0x8090a0b0, type: 6),
      ..._integer('huge', -1, type: 7),
      5,
      ..._text('wide'),
      3,
      0,
      65,
      0,
      0x2d,
      0x4e,
      0,
      0,
      ..._string('duplicate', 'one'),
      ..._string('duplicate', 'two'),
    ], end: 11),
  ], end: 11),
  8,
  0xaa,
  0xbb,
]);

void main() {
  late Directory temp;
  late File schemaFile, cacheFile;
  late LocalAchievementSession session;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('local-achievement-fixture-');
    final directory = Directory(p.join(temp.path, 'appcache', 'stats'));
    await directory.create(recursive: true);
    schemaFile = File(p.join(directory.path, 'UserGameStatsSchema_10.bin'));
    cacheFile = File(p.join(directory.path, 'UserGameStats_42_10.bin'));
    await schemaFile.writeAsBytes(_schema());
    session = LocalAchievementSession(
      appId: 10,
      steamPath: temp.path,
      accountId: '42',
      language: 'schinese',
    );
  });
  tearDown(() async => temp.delete(recursive: true));

  test(
    'typed KV round trip preserves all untouched fields and encodings exactly',
    () {
      final original = _cache();
      expect(BinaryStatsDocument.decode(original).encode(), original);
      expect(
        () => BinaryStatsDocument.decode(
          Uint8List.fromList([0, 97, 0, 2, 98, 0, 1]),
        ),
        throwsFormatException,
      );
      expect(
        () => BinaryStatsDocument.decode(Uint8List.fromList([99, 97, 0])),
        throwsFormatException,
      );
    },
  );

  test(
    'missing cache loads definitions with unknown state and creates nothing',
    () async {
      final snapshot = await session.load();
      expect(snapshot.achievements, hasLength(4));
      expect(snapshot.achievements.every((a) => !a.stateKnown), isTrue);
      expect(snapshot.stats.every((s) => !s.valueKnown), isTrue);
      expect(snapshot.achievements.first.name, '成就 0');
      expect(
        snapshot.achievements.first.iconUrl,
        contains('/community_assets/images/apps/10/image.jpg'),
      );
      expect(await cacheFile.exists(), isFalse);
    },
  );

  test(
    'known zero masks differ from missing groups and high bit is unsigned',
    () async {
      await cacheFile.writeAsBytes(_cache(mask: -2147483648));
      var snapshot = await session.load();
      expect(
        snapshot.achievements.singleWhere((a) => a.id == 'a31').achieved,
        isTrue,
      );
      expect(
        snapshot.achievements.singleWhere((a) => a.id == 'a0').stateKnown,
        isTrue,
      );
      expect(
        snapshot.achievements.singleWhere((a) => a.id == 'missing').stateKnown,
        isFalse,
      );
      await cacheFile.writeAsBytes(_cache(mask: 0));
      snapshot = await session.load();
      expect(
        snapshot.achievements.take(3).every((a) => a.stateKnown && !a.achieved),
        isTrue,
      );
    },
  );

  test(
    'save changes only requested mask bits and exact untouched node bytes',
    () async {
      final original = _cache();
      await cacheFile.writeAsBytes(original);
      await session.load();
      final when = DateTime.fromMillisecondsSinceEpoch(
        2200000000000,
        isUtc: true,
      );
      await session.save({'a31': true}, {}, {'a31': when});
      final decoded = BinaryStatsDocument.decode(await cacheFile.readAsBytes());
      final before = BinaryStatsDocument.decode(original).root.field('cache')!;
      final after = decoded.root.field('cache')!;
      expect(after.field('5')!.field('data')!.type, 2);
      expect(after.field('5')!.field('data')!.value, -2147483647);
      // Newly written type-2 timestamps retain Steam's uint32 bit pattern
      // even though the KV payload is decoded as a signed int32.
      expect(
        after.field('5')!.field('AchievementTimes')!.field('31')!.value,
        2200000000.toSigned(32),
      );
      for (final name in [
        'crc',
        'PendingChanges',
        '7',
        '8',
        '9',
        '10',
        'opaque',
      ]) {
        expect(
          after.field(name)!.encode(),
          before.field(name)!.encode(),
          reason: name,
        );
      }
      expect(
        after.field('5')!.field('AchievementTimes')!.field('0')!.encode(),
        before.field('5')!.field('AchievementTimes')!.field('0')!.encode(),
      );
      expect(
        after.field('5')!.field('AchievementTimes')!.field('30')!.encode(),
        before.field('5')!.field('AchievementTimes')!.field('30')!.encode(),
      );
      expect(
        (await cacheFile.readAsBytes()).sublist((await cacheFile.length()) - 2),
        [0xaa, 0xbb],
      );
      final snapshot = await session.load();
      expect(
        snapshot.achievements.singleWhere((a) => a.id == 'a31').unlockedAt,
        when,
      );
      expect(
        snapshot.achievements.singleWhere((a) => a.id == 'a0').achieved,
        isTrue,
      );
    },
  );

  test(
    'explicit time editing preserves type and null clears only selected time',
    () async {
      await cacheFile.writeAsBytes(_cache());
      await session.load();
      await session.save({}, {}, {
        'a0': DateTime.fromMillisecondsSinceEpoch(1800000000000, isUtc: true),
      });
      var times = BinaryStatsDocument.decode(
        await cacheFile.readAsBytes(),
      ).root.field('cache')!.field('5')!.field('AchievementTimes')!;
      expect(times.field('0')!.type, 7);
      expect(times.field('0')!.value, BigInt.from(1800000000));
      await session.save({}, {}, {'a0': null});
      times = BinaryStatsDocument.decode(
        await cacheFile.readAsBytes(),
      ).root.field('cache')!.field('5')!.field('AchievementTimes')!;
      expect(times.field('0'), isNull);
      expect(times.field('30'), isNotNull);
      final snapshot = await session.load();
      expect(snapshot.achievements.first.achieved, isTrue);
      expect(snapshot.achievements.first.unlockedAt, isNull);
    },
  );

  test(
    'editing another achievement does not invent an existing missing timestamp',
    () async {
      await cacheFile.writeAsBytes(_cache(times: false));
      await session.load();
      await session.save({'a1': true}, {}, {});
      final snapshot = await session.load();
      expect(
        snapshot.achievements.singleWhere((a) => a.id == 'a0').unlockedAt,
        isNull,
      );
      expect(
        snapshot.achievements.singleWhere((a) => a.id == 'a1').unlockedAt,
        isNull,
      );
      await session.save({'a0': false}, {}, {});
      expect((await session.load()).achievements.first.achieved, isFalse);
    },
  );

  test(
    'integer and float statistics retain their cache storage type',
    () async {
      await cacheFile.writeAsBytes(_cache());
      final initial = await session.load();
      expect(initial.stats.singleWhere((s) => s.id == 'ratio').value, 0.75);
      expect(
        initial.stats.singleWhere((s) => s.id == 'nativeFloat').value,
        1.25,
      );
      expect(
        initial.stats.singleWhere((s) => s.id == 'rate').valueKnown,
        isFalse,
      );
      expect(
        initial.stats.singleWhere((s) => s.id == 'rate').permission & 3,
        isNot(0),
      );
      await session.save({}, {
        'score': 44,
        'ratio': 0.5,
        'nativeFloat': 2.5,
      }, {});
      final cache = BinaryStatsDocument.decode(
        await cacheFile.readAsBytes(),
      ).root.field('cache')!;
      expect(cache.field('7')!.field('data')!.type, 10);
      expect(cache.field('7')!.field('data')!.value, 44);
      expect(cache.field('8')!.field('data')!.type, 2);
      expect(cache.field('8')!.field('data')!.value, _floatBits(0.5));
      expect(cache.field('10')!.field('data')!.type, 3);
      expect(cache.field('10')!.field('data')!.value, 2.5);
      final saved = await cacheFile.readAsBytes();
      await expectLater(session.save({}, {'rate': 1}, {}), throwsStateError);
      await expectLater(
        session.save({}, {'score': 101}, {}),
        throwsArgumentError,
      );
      expect(await cacheFile.readAsBytes(), saved);
    },
  );

  test('explicit save alone creates absent cache with zero metadata', () async {
    await session.load();
    await session.save({'a31': true}, {'ratio': 0.25}, {});
    final cache = BinaryStatsDocument.decode(
      await cacheFile.readAsBytes(),
    ).root.field('cache')!;
    expect(cache.field('crc')!.value, 0);
    expect(cache.field('PendingChanges')!.value, 0);
    expect(cache.field('5')!.field('data')!.value, -2147483648);
    expect(cache.field('8')!.field('data')!.type, 2);
    expect(cache.field('8')!.field('data')!.value, _floatBits(0.25));
    expect(
      (await session.load()).achievements
          .singleWhere((a) => a.id == 'missing')
          .stateKnown,
      isFalse,
    );
  });

  for (final changed in ['cache', 'schema']) {
    test('refuses external $changed changes after load', () async {
      await cacheFile.writeAsBytes(_cache());
      await session.load();
      final file = changed == 'cache' ? cacheFile : schemaFile;
      await file.writeAsBytes([...await file.readAsBytes(), 0xcc]);
      final before = await cacheFile.readAsBytes();
      await expectLater(
        session.save({'a1': true}, {}, {}),
        throwsA(isA<LocalAchievementFilesChanged>()),
      );
      expect(await cacheFile.readAsBytes(), before);
    });
  }

  test(
    'replacement failure retains original bytes and cleans temporary file',
    () async {
      final original = _cache();
      await cacheFile.writeAsBytes(original);
      session = LocalAchievementSession(
        appId: 10,
        steamPath: temp.path,
        accountId: '42',
        fileReplacer: (_, _) async =>
            throw const FileSystemException('fixture replace failure'),
      );
      await session.load();
      await expectLater(
        session.save({'a1': true}, {}, {}),
        throwsA(isA<FileSystemException>()),
      );
      expect(await cacheFile.readAsBytes(), original);
      expect(
        await cacheFile.parent
            .list()
            .where((f) => f.path.endsWith('.tmp'))
            .isEmpty,
        isTrue,
      );
    },
  );

  test(
    'rejects unsafe account IDs and mismatched schema before file writes',
    () async {
      for (final account in [
        '../42',
        '42/10',
        '-1',
        '0',
        '4294967296',
        '42.bin',
        '',
      ]) {
        expect(
          () => LocalAchievementSession(
            appId: 10,
            steamPath: temp.path,
            accountId: account,
          ),
          throwsArgumentError,
        );
      }
      expect(
        () => LocalAchievementSession(
          appId: -1,
          steamPath: temp.path,
          accountId: '42',
        ),
        throwsArgumentError,
      );
      await schemaFile.writeAsBytes([
        ..._object('99', _object('stats', [])),
        8,
      ]);
      await expectLater(session.load(), throwsFormatException);
      expect(await cacheFile.exists(), isFalse);
    },
  );
}
