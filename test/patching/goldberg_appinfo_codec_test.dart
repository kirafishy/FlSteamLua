import 'dart:convert';

import 'package:fl_steam_lua/features/patching/goldberg_appinfo_codec.dart';
import 'package:fl_steam_lua/features/patching/goldberg_local_context.dart';
import 'package:fl_steam_lua/features/patching/patch_ini.dart';
import 'package:fl_steam_lua/features/steam_protocol/app_info.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('DLC IDs include shared-depot links and reject invalid AppIDs', () {
    final info = _info({
      'extended': {'listofdlc': '200,201,200,100,0,-1,4294967296'},
      'depots': {
        '101': {'dlcappid': '202', 'depotfromapp': '999'},
        '102': {'dlcappid': 201},
        '103': {'dlcappid': '0'},
        '104': {'dlcappid': '4294967296'},
        '105': {'dlcappid': '-20'},
        'not-a-depot': {'dlcappid': '999'},
      },
    });
    expect(info.dlcAppIds, isNot(contains(202)));
    expect(GoldbergAppInfoCodec.dlcIds(info), {200, 201, 202});
  });

  test('DLC fragment contains resolved names without changing unlock_all', () {
    final files = GoldbergAppInfoCodec.appFiles(
      _info({
        'extended': {'listofdlc': '200,201,202,203'},
      }),
      dlcNames: {
        200: '首个 DLC = Deluxe',
        201: '',
        202: 'Shared DLC',
        203: '  ',
        999: 'Unlisted application',
      },
    );
    expect(files, {
      'configs.app.ini': '[app::dlcs]\n200=首个 DLC = Deluxe\n202=Shared DLC\n',
    });
    expect(files['configs.app.ini'], isNot(contains('unlock_all')));
  });

  test(
    'language flags accept Steam true and 1 while excluding unavailable data',
    () {
      final files = GoldbergAppInfoCodec.appFiles(
        _info({
          'common': {
            'supported_languages': {
              'english': {'supported': 'true'},
              'schinese': {'supported': '1'},
              'japanese': {'supported': true},
              'french': {'supported': 1},
              'german': {'supported': false},
              'spanish': {'supported': '0'},
              'italian': {'supported': 'false'},
              'russian': <String, Object?>{},
              'koreana': 'true',
              'invalid\ncode': {'supported': true},
            },
          },
        }),
        dlcNames: const {},
      );
      expect(files, {
        'supported_languages.txt': 'english\nschinese\njapanese\nfrench\n',
      });
    },
  );

  test(
    'raw depots preserve shared IDs and branches retain real field types',
    () {
      final info = _info({
        'depots': {
          '102': {'depotfromapp': '999'},
          '101': {
            'manifests': {
              'public': {'gid': '123456789'},
            },
          },
          '0': <String, Object?>{},
          '-1': <String, Object?>{},
          '4294967296': <String, Object?>{},
          'maxsize': '500000',
          'branches': {
            'public': {
              'description': 'Public release',
              'pwdrequired': '0',
              'buildid': '123',
              'timeupdated': '1720000000',
            },
            'beta': {
              'description': '',
              'pwdrequired': 'true',
              'buildid': 0,
              'timeupdated': 1720000010,
            },
            'announced': {'description': 'Not published yet'},
            'unknown-build': {'buildid': 'unavailable'},
            'not-a-record': 'ignored',
          },
        },
      });
      expect(info.depots.map((depot) => depot.depotId), isNot(contains(102)));
      final files = GoldbergAppInfoCodec.appFiles(info, dlcNames: const {});
      expect(files['depots.txt'], '101\n102\n');
      expect(jsonDecode(files['branches.json']!), [
        {
          'name': 'public',
          'description': 'Public release',
          'protected': false,
          'build_id': 123,
          'time_updated': 1720000000,
        },
        {
          'name': 'beta',
          'description': '',
          'protected': true,
          'build_id': 0,
          'time_updated': 1720000010,
        },
        {'name': 'announced', 'description': 'Not published yet'},
        {'name': 'unknown-build'},
      ]);
    },
  );

  test(
    'missing or wholly unavailable metadata does not create empty documents',
    () {
      for (final data in [
        <String, dynamic>{},
        <String, dynamic>{
          'extended': {'listofdlc': '200'},
          'common': {
            'supported_languages': {
              'english': {'supported': 'false'},
            },
          },
          'depots': {'branches': <String, Object?>{}},
        },
      ]) {
        expect(
          GoldbergAppInfoCodec.appFiles(_info(data), dlcNames: const {}),
          isEmpty,
        );
      }
    },
  );

  test(
    'default-branch controller references use device priority and UInt64 IDs',
    () {
      final info = _info({
        'config': {
          'steamcontrollerconfigdetails': {
            '77': {
              'controller_type': 'controller_ps5',
              'enabled_branches': 'default',
            },
            '40': {
              'controller_type': 'controller_xboxone',
              'enabled_branches': 'beta, default',
            },
            '30': {
              'controller_type': 'controller_xbox360',
              'enabled_branches': 'default',
            },
            '00030': {
              'controller_type': 'CONTROLLER_XBOX360',
              'enabled_branches': 'DEFAULT',
            },
            '18446744073709551615': {
              'controller_type': 'controller_neptune',
              'enabled_branches': 'default',
            },
            '900': {
              'controller_type': 'controller_touch',
              'enabled_branches': 'default',
            },
            '31': {
              'controller_type': 'controller_xbox360',
              'enabled_branches': 'public',
            },
            '32': {
              'controller_type': 'controller_xboxone',
              'enabled_branches': 'beta',
            },
            '-1': {
              'controller_type': 'controller_xbox360',
              'enabled_branches': 'default',
            },
            '0': {
              'controller_type': 'controller_xbox360',
              'enabled_branches': 'default',
            },
            '18446744073709551616': {
              'controller_type': 'controller_xbox360',
              'enabled_branches': 'default',
            },
            'bad': {
              'controller_type': 'controller_xbox360',
              'enabled_branches': 'default',
            },
          },
        },
      });
      expect(GoldbergAppInfoCodec.controllerReferences(info), [
        BigInt.from(30),
        BigInt.from(40),
        BigInt.from(77),
        BigInt.parse('18446744073709551615'),
      ]);
      expect(GoldbergAppInfoCodec.controllerReferences(_info({})), isEmpty);
    },
  );

  test('DLC names cannot inject extra INI entries or control lines', () {
    final info = _info({
      'extended': {'listofdlc': '200'},
    });
    for (final name in ['DLC\nunlock_all=1', 'DLC\r[other]', 'DLC\x00name']) {
      expect(
        () => GoldbergAppInfoCodec.appFiles(info, dlcNames: {200: name}),
        throwsFormatException,
      );
    }
  });

  test(
    'installed branch Build paths and local identity become actual GB fields',
    () {
      final game = p.absolute('fixture-game');
      final location = p.join(game, 'plugins');
      final dlc = p.absolute('fixture-dlc');
      final context = GoldbergLocalContext(
        gameDirectory: location,
        accountName: 'Local player = 玩家',
        steamId: '76561198000000001',
      );
      final files = GoldbergAppInfoCodec.localFiles(
        context,
        GoldbergLocalData(
          buildId: 120,
          branch: 'beta',
          language: 'schinese',
          applicationPaths: {100: game, 200: dlc},
        ),
        app: _info({
          'depots': {
            'branches': {
              'public': {'buildid': '999', 'timeupdated': '1700000000'},
              'beta': {
                'buildid': '777',
                'timeupdated': '1700000001',
                'description': 'Preview branch',
                'pwdrequired': '1',
              },
            },
          },
        }),
      );
      final appEntries = {
        for (final entry in readPatchIniEntries(files['configs.app.ini']!))
          (entry.section, entry.key): entry.value,
      };
      expect(appEntries, {
        ('app::general', 'branch_name'): 'beta',
        ('app::general', 'is_beta_branch'): '1',
        ('app::paths', '100'): p.relative(game, from: location),
        ('app::paths', '200'): p.relative(dlc, from: location),
      });
      expect(appEntries, isNot(contains(('app::general', 'build_id'))));
      expect(appEntries, isNot(contains(('app::dlcs', 'unlock_all'))));
      expect(jsonDecode(files['branches.json']!), [
        {'name': 'public', 'build_id': 999, 'time_updated': 1700000000},
        {
          'name': 'beta',
          'description': 'Preview branch',
          'protected': true,
          'build_id': 120,
        },
      ]);
      final userEntries = {
        for (final entry in readPatchIniEntries(files['configs.user.ini']!))
          entry.key: entry.value,
      };
      expect(userEntries, {
        'account_name': 'Local player = 玩家',
        'account_steamid': '76561198000000001',
        'language': 'schinese',
      });
      expect(files['supported_languages.txt'], 'schinese\n');
      expect(files['configs.user.ini'], isNot(contains('local_save_path')));
    },
  );

  test('an unchanged public Build retains its known online update time', () {
    final files = GoldbergAppInfoCodec.localFiles(
      const GoldbergLocalContext(gameDirectory: 'unused'),
      const GoldbergLocalData(buildId: 120, branch: 'public'),
      app: _info({
        'depots': {
          'branches': {
            'public': {'buildid': '120', 'timeupdated': '1700000000'},
          },
        },
      }),
    );
    expect(jsonDecode(files['branches.json']!), [
      {'name': 'public', 'build_id': 120, 'time_updated': 1700000000},
    ]);
    expect(files['configs.app.ini'], contains('is_beta_branch=0'));
  });

  test(
    'a known installed branch can be represented without online metadata',
    () {
      final files = GoldbergAppInfoCodec.localFiles(
        const GoldbergLocalContext(gameDirectory: 'unused'),
        const GoldbergLocalData(buildId: 120, branch: 'archived'),
      );
      expect(jsonDecode(files['branches.json']!), [
        {'name': 'archived', 'build_id': 120},
      ]);
    },
  );

  test('missing branch and user information never invent defaults', () {
    expect(
      GoldbergAppInfoCodec.localFiles(
        const GoldbergLocalContext(gameDirectory: 'unused'),
        const GoldbergLocalData(buildId: 120),
      ),
      isEmpty,
    );
  });

  test(
    'local identities and languages reject control lines and invalid IDs',
    () {
      for (final context in [
        const GoldbergLocalContext(
          gameDirectory: 'unused',
          accountName: 'Player\nother=1',
        ),
        const GoldbergLocalContext(gameDirectory: 'unused', steamId: '0'),
        const GoldbergLocalContext(gameDirectory: 'unused', steamId: '-1'),
        const GoldbergLocalContext(
          gameDirectory: 'unused',
          steamId: '18446744073709551616',
        ),
      ]) {
        expect(
          () => GoldbergAppInfoCodec.localFiles(
            context,
            const GoldbergLocalData(),
          ),
          throwsFormatException,
        );
      }
      expect(
        () => GoldbergAppInfoCodec.localFiles(
          const GoldbergLocalContext(gameDirectory: 'unused'),
          const GoldbergLocalData(language: 'english\nother'),
        ),
        throwsFormatException,
      );
    },
  );
}

SteamAppInfo _info(Map<String, dynamic> data) =>
    SteamAppInfo.fromData(100, data);
