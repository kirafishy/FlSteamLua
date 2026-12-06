import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_steam_lua/features/achievements/binary_stats_schema.dart';
import 'package:fl_steam_lua/features/patching/goldberg_schema_codec.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

List<int> _text(String text) => [...utf8.encode(text), 0];
List<int> _string(String key, String value) => [
  1,
  ..._text(key),
  ..._text(value),
];
List<int> _object(String key, List<int> values) => [
  0,
  ..._text(key),
  ...values,
  8,
];
List<int> _integer(String key, int value) => [
  2,
  ..._text(key),
  ...(ByteData(4)..setInt32(0, value, Endian.little)).buffer.asUint8List(),
];
List<int> _floating(String key, double value) => [
  3,
  ..._text(key),
  ...(ByteData(4)..setFloat32(0, value, Endian.little)).buffer.asUint8List(),
];

Uint8List _schemaBytes({double? progressMaximum}) => Uint8List.fromList([
  ..._object(
    '10',
    _object('stats', [
      ..._object('1', [
        ..._integer('type_int', 1),
        ..._string('name', 'score'),
        ..._integer('default', 7),
        ..._integer('value', 901),
        ..._integer('global', 1),
      ]),
      ..._object('2', [
        ..._string('type', 'FLOAT'),
        ..._string('name', 'ratio'),
        ..._string('default', '1.25'),
      ]),
      ..._object('3', [
        ..._integer('type_int', 3),
        ..._string('name', 'average'),
        ..._string('default', '2.5'),
      ]),
      ..._object('4', [
        ..._string('type', 'int'),
        ..._string('name', 'no_explicit_default'),
        ..._integer('value', 777),
      ]),
      ..._object('5', [
        ..._integer('type_int', 4),
        ..._object(
          'bits',
          _object('0', [
            ..._string('name', 'FIRST_SESSION'),
            ..._object('display', [
              ..._object('name', [
                ..._string('english', 'First session'),
                ..._string('schinese', '初次旅程'),
              ]),
              ..._object('desc', [
                ..._string('english', 'Play for the first time'),
                ..._string('schinese', '开始第一次游戏'),
              ]),
              ..._string('hidden', '1'),
              ..._string('icon', 'color.jpg'),
              ..._string('icon_gray', 'https://cdn.example.test/locked.png'),
            ]),
            ..._object('progress', [
              ..._string('min_val', '0'),
              if (progressMaximum == null)
                ..._string('max_val', '10')
              else
                ..._floating('max_val', progressMaximum),
              ..._object('value', [
                ..._string('operation', 'statvalue'),
                ..._string('operand1', 'score'),
              ]),
            ]),
            ..._integer('achieved', 1),
            ..._integer('unlockTime', 1700000000),
          ]),
        ),
      ]),
      ..._object('6', [
        ..._string('type', 'unknown'),
        ..._string('name', 'unsupported'),
      ]),
    ]),
  ),
  8,
]);

void main() {
  test(
    'binary schema keeps stat defaults, exact types and achievement metadata',
    () {
      final schema = BinaryStatsSchema.decode(_schemaBytes());
      final files = GoldbergSchemaCodec.fromBinarySchema(
        schema,
        10,
        language: 'schinese',
      );
      expect(files.keys, unorderedEquals(['achievements.json', 'stats.json']));
      final achievements = jsonDecode(files['achievements.json']!) as List;
      expect(achievements, [
        {
          'description': '开始第一次游戏',
          'displayName': '初次旅程',
          'hidden': 1,
          'icon':
              'https://shared.fastly.steamstatic.com/community_assets/images/apps/10/color.jpg',
          'icongray': 'https://cdn.example.test/locked.png',
          'name': 'FIRST_SESSION',
          'progress': {
            'min_val': '0',
            'max_val': '10',
            'value': {'operation': 'statvalue', 'operand1': 'score'},
          },
        },
      ]);
      expect(jsonDecode(files['stats.json']!), [
        {'name': 'score', 'type': 'int', 'default': '7'},
        {'name': 'ratio', 'type': 'float', 'default': '1.25'},
        {'name': 'average', 'type': 'avgrate', 'default': '2.5'},
        {'name': 'no_explicit_default', 'type': 'int', 'default': '0'},
      ]);
      expect(files['achievements.json'], isNot(contains('achieved')));
      expect(files['achievements.json'], isNot(contains('unlockTime')));
      expect(files['stats.json'], isNot(contains('901')));
      expect(files['stats.json'], isNot(contains('777')));
      expect(files['stats.json'], isNot(contains('global')));

      final fallback = GoldbergSchemaCodec.fromBinarySchema(
        schema,
        10,
        language: 'german',
      );
      expect(
        (jsonDecode(fallback['achievements.json']!) as List).single,
        containsPair('displayName', 'First session'),
      );
      expect(
        () => GoldbergSchemaCodec.fromBinarySchema(schema, 11),
        throwsFormatException,
      );
    },
  );

  test('non-finite binary achievement progress reports a format error', () {
    for (final maximum in [double.nan, double.infinity]) {
      final schema = BinaryStatsSchema.decode(
        _schemaBytes(progressMaximum: maximum),
      );
      expect(
        () => GoldbergSchemaCodec.fromBinarySchema(schema, 10),
        throwsFormatException,
        reason: 'Invalid progress maximum $maximum must stay a data error.',
      );
    }
  });

  test(
    'missing definitions do not create empty or invented configuration files',
    () {
      expect(
        GoldbergSchemaCodec.fromBinarySchema(
          BinaryStatsSchema({
            '10': {'stats': <String, dynamic>{}},
          }),
          10,
        ),
        isEmpty,
      );
      expect(GoldbergSchemaCodec.fromWebSchema({}), isEmpty);
      expect(GoldbergSchemaCodec.inventoryFiles(null), isEmpty);
      expect(GoldbergSchemaCodec.inventoryFiles([]), isEmpty);
      expect(GoldbergSchemaCodec.inventoryFiles(<String, dynamic>{}), isEmpty);
    },
  );

  test(
    'web schema does not guess missing stat types or invent icon/progress data',
    () {
      final files = GoldbergSchemaCodec.fromWebSchema({
        'game': {
          'availableGameStats': {
            'achievements': [
              {
                'name': 'KNOWN',
                'displayName': 'Known achievement',
                'description': 'A definition',
                'hidden': false,
                'icon': 'https://cdn.example.test/color.jpg',
                'icongray': 'http://cdn.example.test/gray.jpg',
                'achieved': true,
              },
            ],
            'stats': [
              {'name': 'unknown_type', 'defaultvalue': 123},
              {'name': 'web_float', 'type': 'float', 'defaultvalue': 3.5},
              {'name': 'web_rate', 'type': 'AVGRATE'},
            ],
          },
        },
      });
      expect(jsonDecode(files['achievements.json']!), [
        {
          'description': 'A definition',
          'displayName': 'Known achievement',
          'hidden': 0,
          'icon': 'https://cdn.example.test/color.jpg',
          'icongray': '',
          'name': 'KNOWN',
        },
      ]);
      expect(jsonDecode(files['stats.json']!), [
        {'name': 'web_float', 'type': 'float', 'default': '3.5'},
        {'name': 'web_rate', 'type': 'avgrate', 'default': '0'},
      ]);
    },
  );

  test(
    'inventory definitions retain string attributes and create one of each',
    () {
      final files = GoldbergSchemaCodec.inventoryFiles([
        {
          'itemdefid': 1001,
          'name': 'Example item',
          'tradable': false,
          'price': 2.5,
          'quantity': 987,
          'tags': ['one', 'two'],
          'attributes': {'enabled': true, 'level': 3},
          'optional': null,
        },
        {'itemdefid': '1002', 'name': 'Second item'},
      ]);
      final items = jsonDecode(files['items.json']!) as Map<String, dynamic>;
      expect(items, {
        '1001': {
          'itemdefid': '1001',
          'name': 'Example item',
          'tradable': 'false',
          'price': '2.5',
          'quantity': '987',
          'tags': '["one","two"]',
          'attributes': '{"enabled":true,"level":3}',
          'optional': 'null',
        },
        '1002': {'itemdefid': '1002', 'name': 'Second item'},
      });
      expect(jsonDecode(files['default_items.json']!), {'1001': 1, '1002': 1});
      for (final item in items.values.cast<Map<String, dynamic>>()) {
        expect(item.values.every((value) => value is String), isTrue);
      }
      final keyed = GoldbergSchemaCodec.inventoryFiles({
        '1001': {'name': 'Keyed definition', 'tradable': true},
      });
      expect(jsonDecode(keyed['items.json']!), {
        '1001': {'name': 'Keyed definition', 'tradable': 'true'},
      });
      expect(jsonDecode(keyed['default_items.json']!), {'1001': 1});
    },
  );

  test(
    'invalid definition archives cannot be mistaken for personal inventory',
    () {
      final invalid = <Object?>[
        'not JSON definitions',
        [42],
        [null],
        [
          <String, dynamic>{'name': 'Missing ID'},
        ],
        [
          <String, dynamic>{'itemid': '1001', 'quantity': 5},
        ],
        [
          <String, dynamic>{'itemdefid': '../outside'},
        ],
        [
          <String, dynamic>{'itemdefid': 0},
        ],
        [
          <String, dynamic>{'itemdefid': -1},
        ],
        [
          <String, dynamic>{'itemdefid': 1.5},
        ],
        [
          <String, dynamic>{'itemdefid': 1, 'invalid': double.nan},
        ],
        [
          <String, dynamic>{'itemdefid': 1, 'invalid': Object()},
        ],
        [
          <String, dynamic>{'itemdefid': '1'},
          <String, dynamic>{'itemdefid': 1},
        ],
        <String, dynamic>{
          '1': <String, dynamic>{'itemdefid': 2},
        },
        <String, dynamic>{
          'invalid': <String, dynamic>{'name': 'Invalid key'},
        },
      ];
      for (final value in invalid) {
        expect(
          () => GoldbergSchemaCodec.inventoryFiles(value),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'cached schema reading ignores and preserves the personal cache',
    () async {
      final parent = Directory(
        p.join(
          Directory.current.path,
          '.temp',
          'offline-native',
          'schema-codec-tests',
        ),
      );
      await parent.create(recursive: true);
      final steam = await parent.createTemp('case-');
      addTearDown(() => steam.delete(recursive: true));
      expect(
        await GoldbergSchemaCodec.readCachedSchema(steam.path, 10),
        isNull,
      );
      final stats = Directory(p.join(steam.path, 'appcache', 'stats'));
      await stats.create(recursive: true);
      final shared = File(p.join(stats.path, 'UserGameStatsSchema_10.bin'));
      final personal = File(p.join(stats.path, 'UserGameStats_42_10.bin'));
      final originalSchema = _schemaBytes();
      const personalBytes = [0xff, 0x77, 0x66, 0x55];
      await shared.writeAsBytes(originalSchema);
      await personal.writeAsBytes(personalBytes);

      final schema = await GoldbergSchemaCodec.readCachedSchema(steam.path, 10);
      expect(schema, isNotNull);
      final files = GoldbergSchemaCodec.fromBinarySchema(schema!, 10);
      final definitions = jsonDecode(files['stats.json']!) as List;
      expect(definitions.first, {
        'name': 'score',
        'type': 'int',
        'default': '7',
      });
      expect(await personal.readAsBytes(), personalBytes);
      expect(await shared.readAsBytes(), originalSchema);
      expect(
        await GoldbergSchemaCodec.readCachedSchema(steam.path, 11),
        isNull,
      );

      await File(
        p.join(stats.path, 'UserGameStatsSchema_11.bin'),
      ).writeAsBytes(originalSchema);
      await expectLater(
        GoldbergSchemaCodec.readCachedSchema(steam.path, 11),
        throwsFormatException,
      );
    },
  );
}
