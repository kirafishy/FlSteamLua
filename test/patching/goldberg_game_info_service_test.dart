import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/patching/goldberg_game_info_service.dart';
import 'package:fl_steam_lua/features/patching/goldberg_local_context.dart';
import 'package:fl_steam_lua/features/patching/patch_ini.dart';
import 'package:fl_steam_lua/features/library/kv1.dart';
import 'package:fl_steam_lua/features/steam_protocol/steam_protocol_service.dart';
import 'package:fl_steam_lua/ui/localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

const _appId = 440;
const _digest = 'fixture-definition-digest';
final _controllerId = BigInt.parse('18446744073709551614');
final _archiveUri = Uri.https(
  'api.steampowered.com',
  '/IGameInventory/GetItemDefArchive/v0001/',
  {'appid': '$_appId', 'digest': _digest},
);
final _controllerUri = Uri.parse(
  'https://community.steamusercontent.com/ugc/fixture/controller.vdf',
);
final _iconUri = Uri.parse(
  'https://shared.fastly.steamstatic.com/community_assets/images/apps/440/color.png',
);
final _grayUri = Uri.parse(
  'https://shared.fastly.steamstatic.com/community_assets/images/apps/440/gray.png',
);
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jVmoAAAAASUVORK5CYII=',
);

Uint8List _originalApi(String interfaces) {
  final bytes = Uint8List(512);
  ByteData.sublistView(bytes)
    ..setUint16(0, 0x5a4d, Endian.little)
    ..setUint32(0x3c, 0x80, Endian.little)
    ..setUint32(0x80, 0x4550, Endian.little)
    ..setUint16(0x84, 0x8664, Endian.little);
  final text = ascii.encode(interfaces);
  bytes.setRange(0x100, 0x100 + text.length, text);
  return bytes;
}

const _controllerVdf = '''
"controller_mappings"
{
  "actions" { "InGame" {} }
  "group"
  {
    "id" "1"
    "mode" "four_buttons"
    "inputs"
    {
      "button_a"
      {
        "activators"
        {
          "Full_Press"
          {
            "bindings" { "binding" "game_action InGame Jump" }
          }
        }
      }
    }
  }
  "preset"
  {
    "name" "InGame"
    "group_source_bindings" { "1" "button_diamond active" }
  }
}
''';

List<int> _zeroTerminated(String value) => [...utf8.encode(value), 0];
List<int> _string(String key, String value) => [
  1,
  ..._zeroTerminated(key),
  ..._zeroTerminated(value),
];
List<int> _object(String key, List<int> children) => [
  0,
  ..._zeroTerminated(key),
  ...children,
  8,
];
List<int> _integer(String key, int value) => [
  2,
  ..._zeroTerminated(key),
  ...(ByteData(4)..setInt32(0, value, Endian.little)).buffer.asUint8List(),
];
List<int> _floating(String key, double value) => [
  3,
  ..._zeroTerminated(key),
  ...(ByteData(4)..setFloat32(0, value, Endian.little)).buffer.asUint8List(),
];

// A shared game schema contains definition defaults and achievement metadata.
// No user statistic values, unlock times, ownership or personal inventory exist.
Uint8List _schema({double? progressMaximum}) => Uint8List.fromList([
  ..._object(
    '$_appId',
    _object('stats', [
      ..._object('1', [
        ..._integer('type_int', 1),
        ..._string('name', 'score'),
        ..._integer('default', 3),
      ]),
      ..._object('2', [
        ..._integer('type_int', 2),
        ..._string('name', 'accuracy'),
        ..._string('default', '1.5'),
      ]),
      ..._object('3', [
        ..._integer('type_int', 4),
        ..._object(
          'bits',
          _object('0', [
            ..._string('name', 'FIRST_ADVENTURE'),
            ..._object('display', [
              ..._object('name', [
                ..._string('english', 'First adventure'),
                ..._string('schinese', '初次冒险'),
              ]),
              ..._object('desc', [
                ..._string('english', 'Begin an adventure'),
                ..._string('schinese', '开始一次冒险'),
              ]),
              ..._integer('hidden', 0),
              ..._string('icon', 'color.png'),
              ..._string('icon_gray', 'gray.png'),
            ]),
            if (progressMaximum != null)
              ..._object('progress', [
                ..._string('min_val', '0'),
                ..._floating('max_val', progressMaximum),
                ..._object('value', [
                  ..._string('operation', 'statvalue'),
                  ..._string('operand1', 'score'),
                ]),
              ]),
          ]),
        ),
      ]),
    ]),
  ),
  8,
]);

SteamAppInfo _application() => SteamAppInfo.fromData(_appId, {
  'common': {
    'name': 'Fixture game',
    'supported_languages': {
      'english': {'supported': '1'},
      'schinese': {'supported': '1'},
      'german': {'supported': '0'},
    },
  },
  'extended': {'listofdlc': '441,442'},
  'depots': {
    '10001': {'name': 'Base game'},
    '10002': {'name': 'DLC depot', 'dlcappid': '441'},
    'branches': {
      'public': {
        'description': 'Release',
        'pwdrequired': '0',
        'buildid': '12345',
        'timeupdated': '1700000000',
      },
    },
  },
  'config': {
    'steamcontrollerconfigdetails': {
      '$_controllerId': {
        'controller_type': 'controller_xboxone',
        'enabled_branches': 'default',
      },
    },
  },
});

class _Settings extends SettingsStore {
  _Settings(super.paths, this.steamDirectory);

  String steamDirectory;

  @override
  String get steamPath => steamDirectory;

  @override
  String get language => 'en';
}

class _Steam extends SteamProtocolService {
  _Steam({required super.settings, required http.Client client})
    : super(paths: settings.paths, httpClient: client);

  final calls = <String>[];
  final appFailures = <int, Exception>{};
  Exception? schemaFailure;
  Uint8List? schemaBytes;
  Exception? inventoryFailure;
  void Function()? onSchema;
  String controllerUrl = _controllerUri.toString();

  @override
  Future<SteamAppInfo> getAppInfo(int appId, {BigInt? accessToken}) async {
    calls.add('app:$appId');
    if (appFailures[appId] case final error?) throw error;
    return appId == _appId
        ? _application()
        : SteamAppInfo.fromData(appId, {
            'common': {'name': 'DLC $appId'},
          });
  }

  @override
  Future<Uint8List> getGameStatsSchema(int appId) async {
    calls.add('schema:$appId');
    onSchema?.call();
    if (schemaFailure case final error?) throw error;
    return schemaBytes ?? _schema();
  }

  @override
  Future<String?> getItemDefinitionDigest(int appId) async {
    calls.add('inventory:$appId');
    if (inventoryFailure case final error?) throw error;
    return _digest;
  }

  @override
  Future<SteamPublishedFile> getPublishedFileDetails(
    int appId,
    BigInt fileId,
  ) async {
    calls.add('published:$appId:$fileId');
    expect(appId, _appId);
    expect(fileId, _controllerId);
    return SteamPublishedFile(
      fileId: fileId,
      url: controllerUrl,
      filename: 'controller.vdf',
      size: utf8.encode(_controllerVdf).length,
    );
  }
}

GoldbergInfoPart _part(GoldbergGameInfoResult result, GoldbergInfoKind kind) =>
    result.parts.singleWhere((part) => part.kind == kind);

List<Map<String, dynamic>> _achievements(GoldbergGameInfoResult result) =>
    (jsonDecode(result.files['achievements.json']!) as List)
        .cast<Map<String, dynamic>>();

void main() {
  late Directory fixture;
  late _Settings settings;
  late _Steam steam;
  late http.Client client;
  late GoldbergGameInfoService service;
  final requests = <Uri>[];
  final responses = <Uri, http.Response>{};

  setUp(() async {
    final parent = Directory(
      p.join(
        Directory.current.path,
        '.temp',
        'offline-native',
        'game-info-service-tests',
      ),
    );
    await parent.create(recursive: true);
    fixture = await parent.createTemp('case-');
    final steamDirectory = Directory(p.join(fixture.path, 'steam'));
    await steamDirectory.create();
    settings = _Settings(
      AppPaths(p.join(fixture.path, 'app')),
      steamDirectory.path,
    );
    requests.clear();
    responses.clear();
    client = MockClient((request) async {
      requests.add(request.url);
      expect(request.method, 'GET');
      expect(request.headers['User-Agent'], 'FlSteamLua');
      if (responses[request.url] case final response?) return response;
      if (request.url == _archiveUri) {
        return http.Response.bytes([
          ...utf8.encode(
            jsonEncode([
              {'itemdefid': 1001, 'name': 'Definition one', 'tradable': false},
              {'itemdefid': '1002', 'name': 'Definition two'},
            ]),
          ),
          0,
        ], 200);
      }
      if (request.url == _controllerUri) {
        return http.Response.bytes(utf8.encode(_controllerVdf), 200);
      }
      if (request.url == _iconUri || request.url == _grayUri) {
        return http.Response.bytes(_png, 200);
      }
      throw StateError('Unexpected fixture download ${request.url}');
    });
    steam = _Steam(settings: settings, client: client);
    service = GoldbergGameInfoService(
      settings: settings,
      steam: steam,
      client: client,
    );
  });

  tearDown(() async {
    service.close();
    steam.dispose();
    settings.dispose();
    client.close();
    await fixture.delete(recursive: true);
  });

  test(
    'all available definitions generate Goldberg files and resolved assets',
    () async {
      final result = await service.generate(_appId, language: 'schinese');
      expect(
        result.files.keys,
        unorderedEquals([
          'steam_appid.txt',
          'configs.app.ini',
          'supported_languages.txt',
          'depots.txt',
          'branches.json',
          'achievements.json',
          'stats.json',
          'items.json',
          'default_items.json',
          'controller/InGame.txt',
        ]),
      );
      expect(result.files['steam_appid.txt'], '440\n');
      expect(
        result.files['configs.app.ini'],
        '[app::dlcs]\n441=DLC 441\n442=DLC 442\n',
      );
      expect(result.files['supported_languages.txt'], 'english\nschinese\n');
      expect(result.files['depots.txt'], '10001\n10002\n');
      expect(jsonDecode(result.files['branches.json']!), [
        {
          'name': 'public',
          'description': 'Release',
          'protected': false,
          'build_id': 12345,
          'time_updated': 1700000000,
        },
      ]);
      expect(jsonDecode(result.files['stats.json']!), [
        {'name': 'score', 'type': 'int', 'default': '3'},
        {'name': 'accuracy', 'type': 'float', 'default': '1.5'},
      ]);
      expect(jsonDecode(result.files['items.json']!), {
        '1001': {
          'itemdefid': '1001',
          'name': 'Definition one',
          'tradable': 'false',
        },
        '1002': {'itemdefid': '1002', 'name': 'Definition two'},
      });
      expect(jsonDecode(result.files['default_items.json']!), {
        '1001': 1,
        '1002': 1,
      });
      expect(result.files['controller/InGame.txt'], 'Jump=A\n');
      final achievement = _achievements(result).single;
      expect(achievement, {
        'name': 'FIRST_ADVENTURE',
        'displayName': '初次冒险',
        'description': '开始一次冒险',
        'hidden': 0,
        'icon': isA<String>(),
        'icongray': isA<String>(),
      });
      final imagePaths = [achievement['icon'], achievement['icongray']];
      expect(imagePaths.toSet(), hasLength(2));
      expect(result.assets.keys, unorderedEquals(imagePaths));
      for (final path in imagePaths) {
        expect(path, startsWith('achievement_images/'));
        expect(result.assets[path], _png);
      }
      expect(
        result.parts.map((part) => part.kind),
        unorderedEquals(
          GoldbergInfoKind.values.where(
            (kind) =>
                kind != GoldbergInfoKind.localConfiguration &&
                kind != GoldbergInfoKind.interfaces,
          ),
        ),
      );
      expect(
        result.parts.every(
          (part) => part.status == GoldbergInfoStatus.complete,
        ),
        isTrue,
      );
      expect(
        result.parts.every((part) => part.issue == GoldbergInfoIssue.none),
        isTrue,
      );
      expect(_part(result, GoldbergInfoKind.dlc).count, 2);
      expect(_part(result, GoldbergInfoKind.achievements).count, 1);
      expect(_part(result, GoldbergInfoKind.statistics).count, 2);
      expect(_part(result, GoldbergInfoKind.inventory).count, 2);
      expect(_part(result, GoldbergInfoKind.controllers).count, 1);
      expect(_part(result, GoldbergInfoKind.images).count, 2);
      expect(result.incomplete, isFalse);
      expect(
        requests,
        unorderedEquals([_archiveUri, _controllerUri, _iconUri, _grayUri]),
      );
      expect(
        steam.calls,
        unorderedEquals([
          'app:440',
          'app:441',
          'app:442',
          'schema:440',
          'inventory:440',
          'published:440:$_controllerId',
        ]),
      );
      expect(
        await fixture
            .list(recursive: true)
            .where((entity) => entity is File)
            .toList(),
        isEmpty,
      );
    },
  );

  test(
    'local context combines installed branch paths identity and only original API interfaces',
    () async {
      final library = Directory(p.join(fixture.path, 'library'));
      final application = Directory(
        p.join(library.path, 'steamapps', 'common', 'fixture'),
      );
      final location = Directory(p.join(application.path, 'plugins'));
      final dlc = Directory(p.join(fixture.path, 'DLC441'));
      final unrelated = Directory(p.join(fixture.path, 'OtherApp'));
      await location.create(recursive: true);
      await dlc.create();
      await unrelated.create();
      final manifest = File(
        p.join(library.path, 'steamapps', 'appmanifest_440.acf'),
      );
      await manifest.writeAsString(
        Kv1.stringify({
          'AppState': {
            'appid': '440',
            'installdir': 'fixture',
            'buildid': '9000',
            'MountedConfig': {'BetaKey': 'public', 'language': 'schinese'},
            'UserConfig': {'BetaKey': 'future-beta', 'language': 'schinese'},
          },
        }),
      );
      final backup = File(p.join(location.path, 'steam_api64.dll.bak'));
      await backup.writeAsBytes(
        _originalApi('SteamClient015\x00SteamUser017\x00'),
      );
      await File(
        p.join(location.path, 'steam_api64.dll'),
      ).writeAsBytes(_originalApi('SteamClient999\x00SteamUser999\x00'));
      final before = await backup.readAsBytes();
      final result = await service.generate(
        _appId,
        localContext: GoldbergLocalContext(
          gameDirectory: location.path,
          applicationDirectory: application.path,
          games: [
            GameEntry(
              appId: 440,
              name: 'Fixture game',
              installPath: application.path,
              libraryPath: library.path,
              isInstalled: true,
            ),
            GameEntry(
              appId: 441,
              name: 'Installed DLC',
              installPath: dlc.path,
              isInstalled: true,
            ),
            GameEntry(
              appId: 442,
              name: 'Unavailable DLC',
              installPath: dlc.path,
            ),
            GameEntry(
              appId: 999,
              name: 'Unrelated app',
              installPath: unrelated.path,
              isInstalled: true,
            ),
          ],
          accountName: 'Local player',
          steamId: '76561198000000001',
        ),
      );
      final appEntries = {
        for (final entry in readPatchIniEntries(
          result.files['configs.app.ini']!,
        ))
          (entry.section, entry.key): entry.value,
      };
      expect(appEntries, {
        ('app::dlcs', '441'): 'DLC 441',
        ('app::dlcs', '442'): 'DLC 442',
        ('app::general', 'branch_name'): 'public',
        ('app::general', 'is_beta_branch'): '0',
        ('app::paths', '440'): p.relative(
          application.path,
          from: location.path,
        ),
        ('app::paths', '441'): p.relative(dlc.path, from: location.path),
      });
      expect(jsonDecode(result.files['branches.json']!), [
        {
          'name': 'public',
          'description': 'Release',
          'protected': false,
          'build_id': 9000,
        },
      ]);
      final user = {
        for (final entry in readPatchIniEntries(
          result.files['configs.user.ini']!,
        ))
          entry.key: entry.value,
      };
      expect(user, {
        'account_name': 'Local player',
        'account_steamid': '76561198000000001',
        'language': 'schinese',
      });
      expect(_achievements(result).single['displayName'], '初次冒险');
      expect(
        result.files['steam_interfaces.txt'],
        'SteamClient015\nSteamUser017\n',
      );
      expect(result.files['supported_languages.txt'], 'english\nschinese\n');
      expect(
        result.parts.map((part) => part.kind),
        unorderedEquals(GoldbergInfoKind.values),
      );
      expect(
        _part(result, GoldbergInfoKind.localConfiguration).status,
        GoldbergInfoStatus.complete,
      );
      expect(
        _part(result, GoldbergInfoKind.interfaces).status,
        GoldbergInfoStatus.complete,
      );
      expect(_part(result, GoldbergInfoKind.interfaces).count, 2);
      expect(result.incomplete, isFalse);
      expect(await backup.readAsBytes(), before);
    },
  );

  test(
    'generation phase and entry progress never reset during downloads',
    () async {
      client.close();
      client = MockClient.streaming((request, body) async {
        requests.add(request.url);
        final List<int> bytes;
        if (request.url == _archiveUri) {
          bytes = utf8.encode(
            jsonEncode([
              {'itemdefid': 1001, 'name': 'Definition'},
            ]),
          );
        } else if (request.url == _controllerUri) {
          bytes = utf8.encode(_controllerVdf);
        } else if (request.url == _iconUri || request.url == _grayUri) {
          bytes = _png;
        } else {
          throw StateError('Unexpected fixture download ${request.url}');
        }
        final middle = bytes.length ~/ 2;
        return http.StreamedResponse(
          Stream.fromIterable([
            bytes.sublist(0, middle),
            bytes.sublist(middle),
          ]),
          200,
        );
      });
      service = GoldbergGameInfoService(
        settings: settings,
        steam: steam,
        client: client,
      );
      final progress = <double>[];
      final messages = <String>[];
      late TaskContext task;
      task = TaskContext(TaskProgress('progress-fixture', 'Generate'), () {
        if (task.task.progress case final value?) progress.add(value);
        messages.add(task.task.message);
      });
      await service.generate(_appId, task: task);
      expect(progress.first, 0);
      expect(progress.last, 1);
      expect(progress.every((value) => value >= 0 && value <= 1), isTrue);
      expect(progress, orderedEquals([...progress]..sort()));
      final texts = localizationsFor('en');
      for (final completed in [1, 2]) {
        expect(
          messages,
          contains(
            texts.goldbergGenerateProgress(
              texts.goldbergGenerateDlc,
              completed,
              2,
            ),
          ),
        );
        expect(
          messages,
          contains(
            texts.goldbergGenerateProgress(
              texts.goldbergGenerateImages,
              completed,
              2,
            ),
          ),
        );
      }
      expect(
        messages,
        contains(
          texts.goldbergGenerateProgress(
            texts.goldbergGenerateControllers,
            1,
            1,
          ),
        ),
      );
      final imageStart = messages.indexOf(texts.goldbergGenerateImages);
      expect(imageStart, greaterThanOrEqualTo(0));
      expect(progress.any((value) => value > .8 && value < 1), isTrue);
    },
  );

  test(
    'unavailable sources preserve DLC and controller output from other sources',
    () async {
      steam.appFailures[442] = const SteamProtocolException('DLC unavailable');
      steam.schemaFailure = const SteamProtocolException('Schema unavailable');
      steam.inventoryFailure = const SteamProtocolException(
        'Inventory unavailable',
      );

      final result = await service.generate(_appId);
      expect(result.files['configs.app.ini'], '[app::dlcs]\n441=DLC 441\n');
      expect(result.files['controller/InGame.txt'], 'Jump=A\n');
      expect(result.files['supported_languages.txt'], 'english\nschinese\n');
      expect(result.files, isNot(contains('achievements.json')));
      expect(result.files, isNot(contains('stats.json')));
      expect(result.files, isNot(contains('items.json')));
      expect(result.assets, isEmpty);
      final dlc = _part(result, GoldbergInfoKind.dlc);
      expect(dlc.status, GoldbergInfoStatus.partial);
      expect(dlc.count, 1);
      expect(dlc.issue, GoldbergInfoIssue.sourceUnavailable);
      for (final kind in [
        GoldbergInfoKind.achievements,
        GoldbergInfoKind.statistics,
        GoldbergInfoKind.inventory,
      ]) {
        expect(_part(result, kind).status, GoldbergInfoStatus.unavailable);
        expect(_part(result, kind).issue, GoldbergInfoIssue.sourceUnavailable);
      }
      expect(
        _part(result, GoldbergInfoKind.controllers).status,
        GoldbergInfoStatus.complete,
      );
      expect(result.incomplete, isTrue);
      expect(requests, [_controllerUri]);
    },
  );

  test(
    'invalid schema JSON preserves DLC inventory and controller results',
    () async {
      for (final maximum in [double.nan, double.infinity]) {
        steam.schemaBytes = _schema(progressMaximum: maximum);
        steam.calls.clear();
        requests.clear();

        final result = await service.generate(_appId);

        expect(
          result.files['configs.app.ini'],
          '[app::dlcs]\n441=DLC 441\n442=DLC 442\n',
        );
        expect(result.files['supported_languages.txt'], 'english\nschinese\n');
        expect(jsonDecode(result.files['items.json']!) as Map, hasLength(2));
        expect(jsonDecode(result.files['default_items.json']!), {
          '1001': 1,
          '1002': 1,
        });
        expect(result.files['controller/InGame.txt'], 'Jump=A\n');
        expect(result.files, isNot(contains('achievements.json')));
        expect(result.files, isNot(contains('stats.json')));
        expect(result.assets, isEmpty);
        for (final kind in [
          GoldbergInfoKind.application,
          GoldbergInfoKind.dlc,
          GoldbergInfoKind.inventory,
          GoldbergInfoKind.controllers,
        ]) {
          expect(_part(result, kind).status, GoldbergInfoStatus.complete);
        }
        for (final kind in [
          GoldbergInfoKind.achievements,
          GoldbergInfoKind.statistics,
        ]) {
          expect(_part(result, kind).status, GoldbergInfoStatus.unavailable);
          expect(_part(result, kind).issue, GoldbergInfoIssue.invalidData);
        }
        expect(result.incomplete, isTrue);
        expect(requests, unorderedEquals([_archiveUri, _controllerUri]));
        expect(
          steam.calls,
          containsAll([
            'schema:440',
            'inventory:440',
            'published:440:$_controllerId',
          ]),
        );
      }
    },
  );

  test(
    'an unavailable schema with no Steam path preserves DLC inventory and controllers',
    () async {
      settings.steamDirectory = '';
      steam.schemaFailure = const SteamProtocolException('Schema unavailable');

      final result = await service.generate(_appId);
      expect(
        result.files['configs.app.ini'],
        '[app::dlcs]\n441=DLC 441\n442=DLC 442\n',
      );
      expect(result.files['controller/InGame.txt'], 'Jump=A\n');
      expect(jsonDecode(result.files['items.json']!) as Map, hasLength(2));
      expect(result.files, isNot(contains('achievements.json')));
      expect(result.files, isNot(contains('stats.json')));
      expect(result.assets, isEmpty);
      for (final kind in [
        GoldbergInfoKind.dlc,
        GoldbergInfoKind.inventory,
        GoldbergInfoKind.controllers,
      ]) {
        expect(_part(result, kind).status, GoldbergInfoStatus.complete);
        expect(_part(result, kind).issue, GoldbergInfoIssue.none);
      }
      for (final kind in [
        GoldbergInfoKind.achievements,
        GoldbergInfoKind.statistics,
      ]) {
        expect(_part(result, kind).status, GoldbergInfoStatus.unavailable);
        expect(_part(result, kind).issue, GoldbergInfoIssue.sourceUnavailable);
      }
      expect(
        _part(result, GoldbergInfoKind.images).status,
        GoldbergInfoStatus.empty,
      );
      expect(result.incomplete, isTrue);
      expect(requests, unorderedEquals([_archiveUri, _controllerUri]));
    },
  );

  test(
    'an online schema failure uses the shared cache and labels its provenance',
    () async {
      steam.schemaFailure = const SteamProtocolException('Schema unavailable');
      final cached = File(
        p.join(
          settings.steamPath,
          'appcache',
          'stats',
          'UserGameStatsSchema_$_appId.bin',
        ),
      );
      await cached.parent.create(recursive: true);
      await cached.writeAsBytes(_schema());

      final result = await service.generate(_appId, language: 'schinese');
      expect(_achievements(result).single['displayName'], '初次冒险');
      expect(jsonDecode(result.files['stats.json']!), hasLength(2));
      for (final kind in [
        GoldbergInfoKind.achievements,
        GoldbergInfoKind.statistics,
      ]) {
        expect(_part(result, kind).status, GoldbergInfoStatus.complete);
        expect(_part(result, kind).issue, GoldbergInfoIssue.cached);
      }
      expect(
        _part(result, GoldbergInfoKind.inventory).issue,
        GoldbergInfoIssue.none,
      );
      expect(
        _part(result, GoldbergInfoKind.images).status,
        GoldbergInfoStatus.complete,
      );
      expect(result.incomplete, isFalse);
      expect(steam.calls.where((call) => call == 'schema:440'), hasLength(1));
    },
  );

  test(
    'cancellation stops later sources and never returns a partial result',
    () async {
      final tasks = TaskCenter();
      addTearDown(tasks.dispose);
      steam.onSchema = () => tasks.cancel(tasks.tasks.single.id);
      GoldbergGameInfoResult? returned;
      final generation = tasks.run(
        'Fixture generation',
        (task) => service.generate(_appId, task: task),
      );
      await expectLater(
        generation.then((result) => returned = result),
        throwsA(isA<TaskCancelled>()),
      );
      expect(returned, isNull);
      expect(tasks.tasks.single.status, TaskStatus.cancelled);
      expect(tasks.tasks.single.outputPath, isNull);
      expect(
        steam.calls,
        unorderedEquals(['app:440', 'app:441', 'app:442', 'schema:440']),
      );
      expect(requests, isEmpty);
      expect(
        await fixture
            .list(recursive: true)
            .where((entity) => entity is File)
            .toList(),
        isEmpty,
      );
    },
  );

  test(
    'a published-file URL outside Steam hosts is rejected before HTTP',
    () async {
      steam.controllerUrl =
          'https://steamcommunity.com.attacker.invalid/controller.vdf';
      final result = await service.generate(_appId);

      expect(result.files, isNot(contains('controller/InGame.txt')));
      expect(
        _part(result, GoldbergInfoKind.controllers).status,
        GoldbergInfoStatus.unavailable,
      );
      expect(_part(result, GoldbergInfoKind.controllers).count, 0);
      expect(result.files, contains('configs.app.ini'));
      expect(result.files, contains('achievements.json'));
      expect(result.files, contains('items.json'));
      expect(requests, unorderedEquals([_archiveUri, _iconUri, _grayUri]));
      expect(
        requests.any((uri) => uri.host.contains('attacker.invalid')),
        isFalse,
      );
      expect(result.incomplete, isTrue);
    },
  );

  test(
    'an image failure preserves the definition without a dangling icon path',
    () async {
      responses[_iconUri] = http.Response('Missing image', 404);
      final result = await service.generate(_appId);
      final achievement = _achievements(result).single;

      expect(achievement['name'], 'FIRST_ADVENTURE');
      expect(achievement['displayName'], 'First adventure');
      expect(achievement['description'], 'Begin an adventure');
      expect(achievement['icon'], '');
      expect(achievement['icongray'], isNotEmpty);
      expect(result.assets, hasLength(1));
      expect(result.assets[achievement['icongray']], _png);
      for (final key in ['icon', 'icongray']) {
        final path = achievement[key] as String;
        expect(path.isEmpty || result.assets.containsKey(path), isTrue);
      }
      expect(
        _part(result, GoldbergInfoKind.achievements).status,
        GoldbergInfoStatus.complete,
      );
      expect(
        _part(result, GoldbergInfoKind.images).status,
        GoldbergInfoStatus.partial,
      );
      expect(_part(result, GoldbergInfoKind.images).count, 1);
      expect(
        _part(result, GoldbergInfoKind.images).issue,
        GoldbergInfoIssue.sourceUnavailable,
      );
      expect(result.incomplete, isTrue);
    },
  );
}
