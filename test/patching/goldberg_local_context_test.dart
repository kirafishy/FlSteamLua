import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/library/kv1.dart';
import 'package:fl_steam_lua/features/patching/goldberg_local_context.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

Uint8List _api({
  bool x64 = false,
  List<String> interfaces = const ['SteamClient020', 'SteamUser023'],
}) {
  final bytes = Uint8List(0x400);
  final header = ByteData.sublistView(bytes);
  header
    ..setUint16(0, 0x5a4d, Endian.little)
    ..setUint32(0x3c, 0x80, Endian.little)
    ..setUint32(0x80, 0x4550, Endian.little)
    ..setUint16(0x84, x64 ? 0x8664 : 0x14c, Endian.little);
  bytes.setRange(
    0x200,
    0x200 + interfaces.join('\u0000').length,
    ascii.encode(interfaces.join('\u0000')),
  );
  return bytes;
}

class _CancelAtCheck extends TaskContext {
  _CancelAtCheck(this.cancelAt)
    : super(TaskProgress('local', 'Local facts'), () {});

  final int cancelAt;
  int checks = 0;

  @override
  void checkCancelled() {
    if (++checks == cancelAt) task.cancellationRequested = true;
    super.checkCancelled();
  }
}

void main() {
  late Directory fixture;
  late Directory library;
  late Directory gameRoot;
  late Directory current;
  late Directory dlcRoot;
  late File manifest;
  late GameEntry game;
  late GameEntry dlc;

  Map<String, dynamic> appState({
    String appId = '440',
    String installName = 'Fixture game',
    String buildId = '12345',
    Map<String, dynamic> user = const {
      'language': 'schinese',
      'BetaKey': 'pending-beta',
    },
    Map<String, dynamic> mounted = const {
      'language': 'english',
      'BetaKey': 'installed-beta',
    },
  }) => {
    'AppState': {
      'appid': appId,
      'installdir': installName,
      'buildid': buildId,
      'UserConfig': user,
      'MountedConfig': mounted,
    },
  };

  Future<void> writeManifest(Map<String, dynamic> values) =>
      manifest.writeAsString(Kv1.stringify(values), encoding: utf8);

  Future<void> writeApi(
    String filename,
    Uint8List bytes, {
    Directory? directory,
  }) => File(p.join((directory ?? current).path, filename)).writeAsBytes(bytes);

  GoldbergLocalContext context({
    List<GameEntry>? games,
    String? language,
    String? directory,
    String? applicationDirectory,
  }) => GoldbergLocalContext(
    gameDirectory: directory ?? current.path,
    applicationDirectory: applicationDirectory,
    games: games ?? [game, dlc],
    accountName: 'Selected player',
    steamId: '76561198000000001',
    language: language,
  );

  setUp(() async {
    final parent = Directory(
      p.join(
        Directory.current.path,
        '.temp',
        'offline-native',
        'local-context-tests',
      ),
    );
    await parent.create(recursive: true);
    fixture = (await parent.createTemp('case-')).absolute;
    library = Directory(p.join(fixture.path, 'library'));
    gameRoot = Directory(
      p.join(library.path, 'steamapps', 'common', 'Fixture game'),
    );
    current = Directory(p.join(gameRoot.path, 'plugins', 'x86'));
    dlcRoot = Directory(
      p.join(library.path, 'steamapps', 'common', 'Fixture DLC'),
    );
    await current.create(recursive: true);
    await dlcRoot.create(recursive: true);
    manifest = File(p.join(library.path, 'steamapps', 'appmanifest_440.acf'));
    game = GameEntry(
      appId: 440,
      name: 'Fixture game',
      isInstalled: true,
      installPath: gameRoot.path,
      libraryPath: library.path,
    );
    dlc = GameEntry(
      appId: 441,
      name: 'Fixture DLC',
      isInstalled: true,
      installPath: dlcRoot.path,
      libraryPath: library.path,
    );
    await writeManifest(appState());
    await writeApi('steam_api.dll.bak', _api());
    await writeApi('steam_api64.dll.bak', _api(x64: true));
  });

  tearDown(() async {
    await fixture.delete(recursive: true);
  });

  test(
    'matching installed manifest supplies build branch language and independent DLC paths',
    () async {
      final missingDlc = GameEntry(
        appId: 442,
        name: 'Missing DLC',
        isInstalled: true,
        installPath: p.join(fixture.path, 'missing-dlc'),
      );
      final sharedDlc = GameEntry(
        appId: 443,
        name: 'Shared DLC',
        isInstalled: true,
        installPath: gameRoot.path,
      );
      final notInstalled = GameEntry(
        appId: 444,
        name: 'Not installed',
        installPath: dlcRoot.path,
      );
      final unrelated = GameEntry(
        appId: 999,
        name: 'Unrelated game',
        isInstalled: true,
        installPath: dlcRoot.path,
      );
      final result = await GoldbergLocalReader.read(
        440,
        context(
          games: [game, dlc, missingDlc, sharedDlc, notInstalled, unrelated],
        ),
        relatedAppIds: {441, 442, 443, 444},
      );

      expect(result.buildId, 12345);
      expect(result.branch, 'installed-beta');
      expect(result.language, 'schinese');
      expect(result.applicationPaths, {440: gameRoot.path, 441: dlcRoot.path});
      expect(result.interfaces, ['SteamClient020', 'SteamUser023']);
      expect(result.configurationUnavailable, isFalse);
      expect(result.interfacesUnavailable, isFalse);
      expect(
        await manifest.readAsString(encoding: utf8),
        Kv1.stringify(appState()),
      );
    },
  );

  test(
    'manifest keys are case insensitive and explicit language takes priority',
    () async {
      await writeManifest({
        'aPpStAtE': {
          'APPID': '440',
          'INSTALLDIR': 'Fixture game',
          'BUILDID': '4294967295',
          'userconfig': {'LANGUAGE': 'schinese', 'betakey': 'pending-beta'},
          'mountedconfig': {'LANGUAGE': 'english', 'BETAKEY': 'public'},
        },
      });
      final result = await GoldbergLocalReader.read(
        440,
        context(language: 'japanese'),
      );
      expect(result.buildId, 0xffffffff);
      expect(result.branch, 'public');
      expect(result.language, 'japanese');
      expect(result.configurationUnavailable, isFalse);
    },
  );

  test(
    'mounted language is a fallback and a pending user beta is not installed branch',
    () async {
      await writeManifest(
        appState(
          user: {'BetaKey': 'pending-beta'},
          mounted: {'language': 'german'},
        ),
      );
      final result = await GoldbergLocalReader.read(
        440,
        context(language: '  '),
      );
      expect(result.branch, isNull);
      expect(result.language, 'german');
    },
  );

  for (final (description, state) in [
    ('different AppID', appState(appId: '570')),
    ('different install directory', appState(installName: 'Fixture DLC')),
    ('escaping install directory', appState(installName: '../Fixture game')),
    ('non-numeric Build', appState(buildId: 'latest')),
    ('Build outside uint32', appState(buildId: '4294967296')),
  ]) {
    test('$description is isolated without losing interfaces', () async {
      await writeManifest(state);
      final result = await GoldbergLocalReader.read(
        440,
        context(language: 'japanese'),
      );
      expect(result.buildId, isNull);
      expect(result.branch, isNull);
      expect(result.language, 'japanese');
      expect(result.configurationUnavailable, isTrue);
      expect(result.interfaces, ['SteamClient020', 'SteamUser023']);
      expect(result.interfacesUnavailable, isFalse);
    });
  }

  test(
    'missing and malformed manifests never prevent backed-up DLL extraction',
    () async {
      await manifest.delete();
      var result = await GoldbergLocalReader.read(440, context());
      expect(result.buildId, isNull);
      expect(result.configurationUnavailable, isFalse);
      expect(result.interfaces, ['SteamClient020', 'SteamUser023']);
      await manifest.writeAsString('"AppState" { "appid"');
      result = await GoldbergLocalReader.read(440, context());
      expect(result.configurationUnavailable, isTrue);
      expect(result.interfacesUnavailable, isFalse);
    },
  );

  test(
    'an explicit existing application root supplies its path without catalogue manifest inference',
    () async {
      final result = await GoldbergLocalReader.read(
        440,
        context(games: [], applicationDirectory: gameRoot.path),
      );
      expect(result.applicationPaths, {440: gameRoot.path});
      expect(result.buildId, isNull);
      expect(result.branch, isNull);
      expect(result.language, isNull);
      expect(result.configurationUnavailable, isFalse);
      expect(result.interfaces, ['SteamClient020', 'SteamUser023']);
    },
  );

  test(
    'an explicit application directory outside the edited location is rejected',
    () async {
      final result = await GoldbergLocalReader.read(
        440,
        context(games: [], applicationDirectory: dlcRoot.path),
      );
      expect(result.applicationPaths, isEmpty);
      expect(result.configurationUnavailable, isTrue);
      expect(result.buildId, isNull);
      expect(result.interfacesUnavailable, isFalse);
    },
  );

  test(
    'a directory without a matching installed catalogue game has no invented root',
    () async {
      final result = await GoldbergLocalReader.read(
        440,
        context(games: [game.copyWith(isInstalled: false)]),
      );
      expect(result.applicationPaths, isEmpty);
      expect(result.buildId, isNull);
      expect(result.branch, isNull);
      expect(result.interfaces, ['SteamClient020', 'SteamUser023']);
    },
  );

  test('only current-directory original .bak DLLs supply interfaces', () async {
    await writeApi('steam_api.dll', _api(interfaces: ['SteamClient999']));
    await writeApi(
      'steam_api64.dll',
      _api(x64: true, interfaces: ['SteamClient998']),
    );
    await writeApi(
      'steam_api.dll.bak',
      _api(interfaces: ['SteamClient997']),
      directory: gameRoot,
    );
    final nested = Directory(p.join(current.path, 'nested'));
    await nested.create();
    await writeApi(
      'steam_api.dll.bak',
      _api(interfaces: ['SteamClient996']),
      directory: nested,
    );
    final result = await GoldbergLocalReader.read(440, context());
    expect(result.interfaces, ['SteamClient020', 'SteamUser023']);
    expect(result.interfacesUnavailable, isFalse);
  });

  test(
    'missing original backups are empty while invalid PE headers are unavailable',
    () async {
      await File(p.join(current.path, 'steam_api.dll.bak')).delete();
      await File(p.join(current.path, 'steam_api64.dll.bak')).delete();
      await writeApi('steam_api.dll', _api());
      var result = await GoldbergLocalReader.read(440, context());
      expect(result.interfaces, isEmpty);
      expect(result.interfacesUnavailable, isFalse);
      await writeApi(
        'steam_api.dll.bak',
        Uint8List.fromList(ascii.encode('SteamClient020')),
      );
      result = await GoldbergLocalReader.read(440, context());
      expect(result.interfaces, isEmpty);
      expect(result.interfacesUnavailable, isTrue);
      expect(result.buildId, 12345);
    },
  );

  test(
    'an invalid backup architecture does not discard the other valid backup',
    () async {
      await writeApi('steam_api.dll.bak', _api(x64: true));
      final result = await GoldbergLocalReader.read(440, context());
      expect(result.interfaces, ['SteamClient020', 'SteamUser023']);
      expect(result.interfacesUnavailable, isTrue);
    },
  );

  test(
    'different versions of one interface across architectures are not combined',
    () async {
      await writeApi(
        'steam_api64.dll.bak',
        _api(x64: true, interfaces: ['SteamClient019', 'SteamUser023']),
      );
      final result = await GoldbergLocalReader.read(440, context());
      expect(result.interfaces, isEmpty);
      expect(result.interfacesUnavailable, isTrue);
      expect(result.buildId, 12345);
    },
  );

  test(
    'cancellation is rethrown before work and between local phases',
    () async {
      for (final check in [1, 5, 8]) {
        final task = _CancelAtCheck(check);
        await expectLater(
          GoldbergLocalReader.read(
            440,
            context(),
            relatedAppIds: {441},
            task: task,
          ),
          throwsA(isA<TaskCancelled>()),
        );
        expect(task.checks, check);
      }
    },
  );

  test(
    'invalid public directory inputs are rejected at the boundary',
    () async {
      await expectLater(
        GoldbergLocalReader.read(440, context(directory: 'relative-game')),
        throwsFormatException,
      );
      await expectLater(
        GoldbergLocalReader.read(
          440,
          context(directory: p.join(fixture.path, 'absent')),
        ),
        throwsA(isA<FileSystemException>()),
      );
    },
  );
}
