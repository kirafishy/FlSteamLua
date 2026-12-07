import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:fl_steam_lua/features/library/lua_directories.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _ToggleLibrary extends LibraryService {
  _ToggleLibrary({required super.paths, required super.settings});

  int scans = 0;
  int detections = 0;
  Completer<void>? detectGate;
  Completer<void>? detectStarted;

  @override
  Future<String?> detectSteamPath() async {
    detections++;
    final gate = detectGate;
    if (gate != null) {
      detectGate = null;
      detectStarted!.complete();
      await gate.future;
    }
    return super.detectSteamPath();
  }

  @override
  Future<void> scan({TaskContext? context}) {
    scans++;
    return super.scan(context: context);
  }
}

void main() {
  late Directory fixture;
  late Directory steam;
  late SettingsStore settings;
  late _ToggleLibrary library;

  Future<File> write(String path, String content) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    return file.writeAsString(content);
  }

  setUp(() async {
    fixture = await Directory.systemTemp.createTemp('lua-toggle-');
    steam = await Directory(p.join(fixture.path, 'Steam')).create();
    final paths = AppPaths(p.join(fixture.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('steamPath', steam.path);
    library = _ToggleLibrary(paths: paths, settings: settings);
  });

  tearDown(() async {
    library.dispose();
    settings.dispose();
    await fixture.delete(recursive: true);
  });

  test('clearing Lua keeps the independent Steam and user metadata', () {
    final played = DateTime.utc(2026, 12, 1);
    final game = GameEntry(
      appId: 10,
      name: 'Named game',
      luaPath: 'config/lua/Disable/10.lua',
      luaEnabled: false,
      versionPinned: true,
      installPath: 'common/Test',
      executablePath: 'common/Test/game.exe',
      libraryPath: 'Steam',
      isInstalled: true,
      isRunning: true,
      isFavorite: true,
      ownership: GameOwnership.owned,
      playtimeMinutes: 240,
      lastPlayed: played,
      sizeOnDisk: 1234,
      coverUrl: 'https://example.test/10.jpg',
    );

    final cleared = game.clearLua();

    expect(cleared.luaPath, isNull);
    expect(cleared.hasLua, isFalse);
    expect(cleared.versionPinned, isFalse);
    expect(cleared.appId, 10);
    expect(cleared.name, game.name);
    expect(cleared.installPath, game.installPath);
    expect(cleared.executablePath, game.executablePath);
    expect(cleared.libraryPath, game.libraryPath);
    expect(cleared.isInstalled, isTrue);
    expect(cleared.isRunning, isTrue);
    expect(cleared.isFavorite, isTrue);
    expect(cleared.ownership, GameOwnership.owned);
    expect(cleared.playtimeMinutes, 240);
    expect(cleared.lastPlayed, played);
    expect(cleared.sizeOnDisk, 1234);
    expect(cleared.coverUrl, game.coverUrl);
  });

  test(
    'full scans wait for pending Lua reconciliation before reading',
    () async {
      await write(
        p.join(steam.path, 'config', 'lua', '10.lua'),
        'addappid(10)',
      );
      final started = Completer<void>();
      final gate = Completer<void>();
      library
        ..detectStarted = started
        ..detectGate = gate;
      final local = library.refreshLuaApps([10]);
      await started.future;

      final full = library.scan();
      await Future<void>.delayed(Duration.zero);
      expect(library.detections, 1);
      expect(library.isScanning, isFalse);

      gate.complete();
      await Future.wait([local, full]);
      expect(library.detections, 2);
      expect(library.games.single.luaEnabled, isTrue);
    },
  );

  test('Lua events and AppIDs received during reconciliation remain queued for another pass', () async {
    final first = await write(
      p.join(steam.path, 'config', 'lua', '10.lua'),
      'addappid(10)',
    );
    final second = await write(
      p.join(steam.path, 'config', 'lua', '20.lua'),
      'addappid(20)',
    );
    final started = Completer<void>();
    final gate = Completer<void>();
    library
      ..detectStarted = started
      ..detectGate = gate;
    final work = library.refreshLuaApps([10]);
    await started.future;
    final merged = library.refreshLuaApps([20]);
    expect(merged, same(work));
    await first.writeAsString('addappid(10)\nsetManifestid(11,"123",0)');
    library.handleLuaFileEvent(FileSystemModifyEvent(first.path, false, true));
    gate.complete();
    await work;
    await library.flushLuaEvents();

    expect(library.scans, 0);
    expect(library.games.map((game) => game.appId).toSet(), {10, 20});
    expect(
      library.games.singleWhere((game) => game.appId == 10).versionPinned,
      isTrue,
    );
    expect(
      library.games.singleWhere((game) => game.appId == 20).luaPath,
      second.path,
    );
  });

  test('a refresh requested at scan completion starts a new scan', () async {
    final source = await write(
      p.join(steam.path, 'config', 'lua', '10.lua'),
      'addappid(10)',
    );
    Future<void>? followUp;
    library.addListener(() {
      if (library.isScanning || followUp != null) return;
      source.writeAsStringSync('addappid(10)\nsetManifestid(11,"123",0)');
      followUp = library.scan();
    });

    await library.scan();
    await followUp;

    expect(library.detections, 2);
    expect(library.games.single.versionPinned, isTrue);
  });

  test(
    'a failed catalogue update reports its error and does not block the next',
    () async {
      final source = await write(
        p.join(steam.path, 'config', 'lua', '10.lua'),
        'addappid(10)',
      );
      final records = await write(
        library.paths.file(p.join('data', 'library.json')),
        '{',
      );

      await expectLater(library.refreshLuaApps([10]), throwsFormatException);
      await records.delete();
      await library.refreshLuaApps([10]);

      expect(library.games.single.luaPath, source.path);
      expect(library.scans, 0);
    },
  );

  test('Lua toggles publish the changed game without a full scan', () async {
    final source = await write(
      p.join(steam.path, 'config', 'lua', '10.lua'),
      '-- keep\naddappid(10)\nsetManifestid(11,"123",0)',
    );
    await write(p.join(steam.path, 'config', 'lua', '20.lua'), 'addappid(20)');
    await library.scan();
    await library.updateGameMetadata(
      10,
      name: 'Named Lua game',
      coverUrl: 'https://example.test/10.jpg',
    );
    await library.setFavorite(10, true);
    final other = library.games.singleWhere((game) => game.appId == 20);
    final scanningStates = <bool>[];
    library.addListener(() => scanningStates.add(library.isScanning));

    await library.toggleLua(10, false);

    expect(
      library.scans,
      1,
      reason: 'A local toggle must not rescan the library.',
    );
    expect(scanningStates, [false]);
    final disabled = library.games.singleWhere((game) => game.appId == 10);
    expect(disabled.luaEnabled, isFalse);
    expect(disabled.luaPath, p.join(source.parent.path, 'Disable', '10.lua'));
    expect(disabled.name, 'Named Lua game');
    expect(disabled.coverUrl, 'https://example.test/10.jpg');
    expect(disabled.isFavorite, isTrue);
    expect(disabled.versionPinned, isTrue);
    expect(await source.exists(), isFalse);
    expect(await File(disabled.luaPath!).readAsString(), contains('-- keep'));
    expect(library.games.singleWhere((game) => game.appId == 20), same(other));

    await library.toggleLua(10, true);

    expect(library.scans, 1);
    expect(scanningStates, [false, false]);
    final enabled = library.games.singleWhere((game) => game.appId == 10);
    expect(enabled.luaEnabled, isTrue);
    expect(enabled.luaPath, source.path);
    expect(await source.readAsString(), contains('-- keep'));
  });

  test('an unchanged Lua toggle does not scan or publish an update', () async {
    await write(p.join(steam.path, 'config', 'lua', '10.lua'), 'addappid(10)');
    await library.scan();
    final before = library.games.single;
    var notifications = 0;
    library.addListener(() => notifications++);

    await library.toggleLua(10, true);

    expect(library.scans, 1);
    expect(notifications, 0);
    expect(library.games.single, same(before));
  });

  test(
    'Lua reconciliation is silent when catalogue state is unchanged',
    () async {
      final source = await write(
        p.join(steam.path, 'config', 'lua', '10.lua'),
        'addappid(10)',
      );
      await library.scan();
      final before = library.games.single;
      var notifications = 0;
      library.addListener(() => notifications++);

      await source.writeAsString('-- external text edit\naddappid(10)');
      await library.refreshLuaApps([10]);

      expect(library.scans, 1);
      expect(notifications, 0);
      expect(library.games.single, same(before));
    },
  );

  test('Lua reconciliation reads only affected AppIDs', () async {
    final source = await write(
      p.join(steam.path, 'config', 'lua', '10.lua'),
      'addappid(10)',
    );
    final otherFile = await write(
      p.join(steam.path, 'config', 'lua', '20.lua'),
      'addappid(20)',
    );
    await library.scan();
    final other = library.games.singleWhere((game) => game.appId == 20);
    final scanningStates = <bool>[];
    library.addListener(() => scanningStates.add(library.isScanning));

    await source.writeAsString('addappid(10)\nsetManifestid(11,"123",0)');
    await otherFile.writeAsBytes([0xff]);
    await library.refreshLuaApps([10]);

    expect(library.scans, 1);
    expect(scanningStates, [false]);
    expect(
      library.games.firstWhere((game) => game.appId == 10).versionPinned,
      isTrue,
    );
    expect(library.games.firstWhere((game) => game.appId == 20), same(other));
    expect(library.warnings, isEmpty);
  });

  test(
    'external Lua rename removes the old AppID and adds its new AppID',
    () async {
      final source = await write(
        p.join(steam.path, 'config', 'lua', '0010.LUA'),
        'addappid(10)',
      );
      await library.scan();
      var notifications = 0;
      library.addListener(() => notifications++);
      final renamed = await source.rename(
        p.join(source.parent.path, '0030.LUA'),
      );

      await library.refreshLuaApps([10, 30]);

      expect(library.scans, 1);
      expect(notifications, 1);
      expect(library.games.single.appId, 30);
      expect(library.games.single.luaPath, renamed.path);
      expect(library.games.single.luaEnabled, isTrue);

      await library.refreshLuaApps([10, 30]);
      expect(notifications, 1);
    },
  );

  for (final installed in [false, true]) {
    test(
      'removing Lua keeps a Steam manifest entry installed=$installed',
      () async {
        final source = await write(
          p.join(steam.path, 'config', 'lua', '10.lua'),
          'addappid(10)\nsetManifestid(11,"123",0)',
        );
        await write(
          p.join(steam.path, 'steamapps', 'appmanifest_10.acf'),
          '"AppState" { "appid" "10" "name" "Steam game" "installdir" "Test" }',
        );
        if (installed) {
          await Directory(p.join(steam.path, 'steamapps', 'common', 'Test'))
              .create(recursive: true);
        }
        await library.scan();
        await library.setFavorite(10, true);
        await library.updateGameMetadata(10, name: 'Named game');
        await source.delete();

        await library.refreshLuaApps([10]);

        expect(library.scans, 1);
        final game = library.games.single;
        expect(game.luaPath, isNull);
        expect(game.hasLua, isFalse);
        expect(game.versionPinned, isFalse);
        expect(game.name, 'Named game');
        expect(game.isFavorite, isTrue);
        expect(game.isInstalled, installed);
        expect(game.libraryPath, steam.path);
      },
    );
  }

  test('Lua reappearance keeps saved metadata without a full scan', () async {
    final source = await write(
      p.join(steam.path, 'config', 'lua', '10.lua'),
      'addappid(10)',
    );
    await library.scan();
    await library.updateGameMetadata(
      10,
      name: 'Saved title',
      coverUrl: 'https://example.test/10.jpg',
    );
    await library.setFavorite(10, true);
    await source.delete();
    await library.refreshLuaApps([10]);
    expect(library.games, isEmpty);
    await source.writeAsString('addappid(10)');

    await library.refreshLuaApps([10]);

    expect(library.scans, 1);
    expect(library.games.single.name, 'Saved title');
    expect(library.games.single.coverUrl, 'https://example.test/10.jpg');
    expect(library.games.single.isFavorite, isTrue);
  });

  test('Lua save and deletion only reconcile their affected AppID', () async {
    await write(p.join(steam.path, 'config', 'lua', '10.lua'), 'addappid(10)');
    await library.scan();

    await library.saveLua(10, 'addappid(10)\nsetManifestid(11,"123",0)');
    expect(library.scans, 1);
    expect(library.games.single.versionPinned, isTrue);

    await library.deleteLua(10);
    expect(library.scans, 1);
    expect(library.games, isEmpty);
  });

  test(
    'pure Lua import and batch operations do not scan Steam libraries',
    () async {
      final first = await write(
        p.join(fixture.path, 'input', '10.lua'),
        'addappid(10)',
      );
      final second = await write(
        p.join(fixture.path, 'input', '0020.LUA'),
        'addappid(20)',
      );

      final imported = await library.importFiles([first.path, second.path]);
      expect(imported.errors, isEmpty);
      expect(library.scans, 0);
      expect(library.games.map((game) => game.appId).toSet(), {10, 20});

      await library.setLuaEnabled([10, 20], false);
      expect(library.scans, 0);
      expect(library.games.every((game) => !game.luaEnabled), isTrue);

      await library.deleteLuaFiles([10, 20]);
      expect(library.scans, 0);
      expect(library.games, isEmpty);
    },
  );

  test('Lua toggles preserve numeric filenames and extension casing', () async {
    final source = await write(
      p.join(steam.path, 'config', 'lua', '0010.LUA'),
      'addappid(10)',
    );
    await library.scan();

    await library.toggleLua(10, false);

    expect(library.scans, 1);
    expect(
      library.games.single.luaPath,
      p.join(source.parent.path, 'Disable', '0010.LUA'),
    );
    expect(library.games.single.luaEnabled, isFalse);

    await library.toggleLua(10, true);

    expect(library.scans, 1);
    expect(library.games.single.luaPath, source.path);
    expect(library.games.single.luaEnabled, isTrue);
    expect(await source.readAsString(), 'addappid(10)');
  });

  test(
    'a failed Lua move leaves the published state and source intact',
    () async {
      final source = await write(
        p.join(steam.path, 'config', 'lua', '10.lua'),
        '-- enabled\naddappid(10)',
      );
      final target = await write(
        p.join(source.parent.path, 'Disable', '10.lua'),
        '-- existing disabled\naddappid(10)',
      );
      await library.scan();
      final before = library.games.single;
      var notifications = 0;
      library.addListener(() => notifications++);

      await expectLater(
        library.toggleLua(10, false),
        throwsA(isA<FileSystemException>()),
      );

      expect(library.scans, 1);
      expect(notifications, 0);
      expect(library.games.single, same(before));
      expect(await source.readAsString(), '-- enabled\naddappid(10)');
      expect(await target.readAsString(), '-- existing disabled\naddappid(10)');
    },
  );

  for (final corePinned in [false, true]) {
    test(
      'Lua toggle reconciles enabled duplicates and manifest pins corePinned=$corePinned',
      () async {
        final extra = p.join(steam.path, 'extra');
        final directories = LuaDirectories(steam.path);
        await directories.save([extra]);
        final core = await write(
          p.join(directories.coreDefault, '10.lua'),
          'addappid(10)${corePinned ? '\nsetManifestid(11,"111",0)' : ''}',
        );
        final secondary = await write(
          p.join(extra, '10.lua'),
          'addappid(10)${!corePinned ? '\nsetManifestid(11,"222",0)' : ''}',
        );
        await library.scan();
        expect(library.games.single.luaPath, core.path);
        expect(library.games.single.versionPinned, isTrue);

        await library.toggleLua(10, false);

        expect(library.scans, 1);
        expect(library.games.single.luaPath, secondary.path);
        expect(library.games.single.luaEnabled, isTrue);
        expect(library.games.single.versionPinned, !corePinned);

        await library.toggleLua(10, false);

        expect(library.scans, 1);
        expect(library.games.single.luaEnabled, isFalse);
        expect(
          library.games.single.luaPath,
          p.join(extra, 'Disable', '10.lua'),
        );
        expect(library.games.single.versionPinned, !corePinned);

        await library.toggleLua(10, true);

        expect(library.scans, 1);
        expect(library.games.single.luaEnabled, isTrue);
        expect(library.games.single.luaPath, secondary.path);
        expect(library.games.single.versionPinned, !corePinned);
      },
    );
  }
}
