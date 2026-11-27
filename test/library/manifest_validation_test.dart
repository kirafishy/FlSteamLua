import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/kernel/kernel_models.dart';
import 'package:fl_steam_lua/features/library/kv1.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:fl_steam_lua/features/library/process_observer.dart';
import 'package:fl_steam_lua/platform/windows/dedicated_steam_launcher.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('literal manifest pins', () {
    test('reads mixed case, quotes, multiline calls and last target', () {
      final pins = LuaManifestPins.parse('''
addappid(10)
SetMANIFESTid (
  11, -- target depot
  '000123'
)
setmanifestid(12, "18446744073709551615", 200)
setmanifestid(11, '456')
''');
      expect(pins.values, {11: '456', 12: '18446744073709551615'});
    });

    test('ignores line and long comments, strings and member calls', () {
      final pins = LuaManifestPins.parse(r'''
-- setManifestid(11, "1")
--[=[ setManifestid(12, "2") ]=]
local a = "setManifestid(13, '3')"
local b = 'escaped \' setManifestid(14, "4")'
local c = [==[setManifestid(15, "5")]==]
object.setManifestid(16, '6')
object:setManifestid(17, '7')
setManifestid(18, '8')
''');
      expect(pins.values, {18: '8'});
    });

    test('ignores expressions, invalid IDs and incomplete calls', () {
      final pins = LuaManifestPins.parse('''
setManifestid(depot, '1')
setManifestid(11, tostring(123))
setManifestid(12, '12' .. '3')
setManifestid(13, '0')
setManifestid(0, '123')
setManifestid(4294967296, '123')
setManifestid(14, '18446744073709551616')
setManifestid(15, '-1')
setManifestid(16, 'no')
setManifestid(17, '123'
''');
      expect(pins.values, isEmpty);
    });

    test('format-only edits and removals are not new targets', () {
      final before = LuaManifestPins.parse('setManifestid(11, "123")');
      expect(
        LuaManifestPins.parse(
          "SETMANIFESTID (11, '000123', 999)",
        ).addsOrChanges(before),
        isFalse,
      );
      expect(
        LuaManifestPins.parse('-- removed').addsOrChanges(before),
        isFalse,
      );
      expect(
        LuaManifestPins.parse('setManifestid(11, "124")').addsOrChanges(before),
        isTrue,
      );
    });

    test('uncalled function targets do not override top-level targets', () {
      final before = LuaManifestPins.parse('setManifestid(11, "123")');
      const source = '''
setManifestid(11, '123')
function configure()
  setManifestid(11, '456')
end
''';
      final after = LuaManifestPins.parse(source);
      expect(after.values, {11: '123'});
      expect(after.addsOrChanges(before), isFalse);
      expect(
        LuaManifestPins.parse(
          '$source\nsetManifestid(11, "789")',
        ).addsOrChanges(before),
        isTrue,
      );
    });

    test('false condition and nested blocks do not add active targets', () {
      final before = LuaManifestPins.parse('setManifestid(11, "123")');
      const source = '''
setManifestid(11, '123')
if false then
  setManifestid(11, '456')
  while false do
    do setManifestid(12, '789') end
  end
  repeat setManifestid(13, '999') until true
end
''';
      final after = LuaManifestPins.parse(source);
      expect(after.values, {11: '123'});
      expect(after.addsOrChanges(before), isFalse);
      expect(
        LuaManifestPins.parse(
          '$source\nsetManifestid(14, "321")',
        ).addsOrChanges(before),
        isTrue,
      );
    });
  });

  late Directory fixture;
  late Directory steam;
  late AppPaths paths;
  late SettingsStore settings;
  late LibraryService library;
  final opened = <Uri>[];
  var processes = <RunningProcess>[];
  Object? processError;
  Object? openError;
  var openSuccess = true;
  var kernelAvailable = true;
  Future<void> Function(Duration) delay = (_) async {};

  Future<File> write(String path, String text) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    return file.writeAsString(text);
  }

  Future<File> game({bool installed = true, bool enabled = true}) async {
    if (installed) {
      await write(
        p.join(steam.path, 'steamapps', 'appmanifest_10.acf'),
        Kv1.stringify({
          'AppState': {
            'appid': '10',
            'name': 'Fixture game',
            'installdir': 'game-10',
            'StateFlags': '4',
          },
        }),
      );
      await write(
        p.join(steam.path, 'steamapps', 'common', 'game-10', 'game.exe'),
        'fixture',
      );
    }
    final file = await write(
      p.joinAll([
        steam.path,
        'config',
        'lua',
        if (!enabled) 'Disable',
        '10.lua',
      ]),
      'addappid(10)\nsetManifestid(11, "123")',
    );
    await library.scan();
    return file;
  }

  setUp(() async {
    fixture = await Directory.systemTemp.createTemp('flsl-validation-');
    steam = await Directory(p.join(fixture.path, 'Steam')).create();
    paths = AppPaths(p.join(fixture.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('steamPath', steam.path);
    opened.clear();
    processes = [];
    processError = null;
    openError = null;
    openSuccess = true;
    kernelAvailable = true;
    delay = (_) async {};
    library = LibraryService(
      paths: paths,
      settings: settings,
      processSnapshotReader: () async {
        if (processError != null) throw processError!;
        return processes;
      },
      validationDelay: (duration) => delay(duration),
      canApplyManifestOverrides: () async => kernelAvailable,
      uriOpener: (uri) async {
        if (openError != null) throw openError!;
        opened.add(uri);
        return openSuccess;
      },
    );
  });

  tearDown(() async {
    library.dispose();
    settings.dispose();
    await fixture.delete(recursive: true);
  });

  test('manual verification uses Steam validate URI', () async {
    await game();
    await library.validateGameFiles(10);
    expect(opened.map((uri) => uri.toString()), ['steam://validate/10']);
  });

  test('manual verification rejects uninstalled and running games', () async {
    await game(installed: false);
    await expectLater(
      library.validateGameFiles(10),
      throwsA(GameValidationUnavailable.notInstalled),
    );
    await game();
    processes = [
      RunningProcess(
        pid: 100,
        executablePath: library.games.single.executablePath!,
      ),
    ];
    await expectLater(
      library.validateGameFiles(10),
      throwsA(GameValidationUnavailable.running),
    );
    expect(opened, isEmpty);
  });

  test('editor saves changed target before requesting verification', () async {
    final file = await game();
    const changed = 'addappid(10)\nsetManifestid(11, "456")';
    final outcome = await library.saveLua(10, changed);
    expect(outcome.status, LuaValidationStatus.requested);
    expect(await file.readAsString(), changed);
    expect(opened.single.toString(), 'steam://validate/10');
  });

  test('newly added target requests verification', () async {
    await game();
    final result = await library.requestValidationAfterLuaChange(
      10,
      null,
      'setManifestid(11, "123")',
    );
    expect(result.status, LuaValidationStatus.requested);
  });

  test(
    'unavailable kernel skips automatic validation but allows manual',
    () async {
      final file = await game();
      kernelAvailable = false;
      final result = await library.saveLua(10, 'setManifestid(11, "456")');
      expect(result.status, LuaValidationStatus.skippedKernelUnavailable);
      expect(await file.readAsString(), 'setManifestid(11, "456")');
      expect(opened, isEmpty);
      await library.validateGameFiles(10);
      expect(opened.single.toString(), 'steam://validate/10');
    },
  );

  test('ordinary edits, equal IDs and removed targets do not verify', () async {
    await game();
    for (final after in [
      'addappid(10)\n-- changed comment\nSETMANIFESTID(11, "000123")',
      'addappid(10)',
      '-- setManifestid(11, "456")',
    ]) {
      final result = await library.requestValidationAfterLuaChange(
        10,
        'setManifestid(11, "123")',
        after,
      );
      expect(result.status, LuaValidationStatus.notNeeded);
    }
    expect(opened, isEmpty);
  });

  for (final state in ['disabled', 'uninstalled']) {
    test('$state Lua changes save without verification', () async {
      final file = await game(
        enabled: state != 'disabled',
        installed: state != 'uninstalled',
      );
      final result = await library.saveLua(10, 'setManifestid(11, "456")');
      expect(result.status, LuaValidationStatus.notNeeded);
      expect(await file.readAsString(), 'setManifestid(11, "456")');
      expect(opened, isEmpty);
    });
  }

  test('running game is skipped after saving its new target', () async {
    final file = await game();
    processes = [
      RunningProcess(
        pid: 100,
        executablePath: library.games.single.executablePath!,
      ),
    ];
    final result = await library.saveLua(10, 'setManifestid(11, "456")');
    expect(result.status, LuaValidationStatus.skippedRunning);
    expect(await file.readAsString(), 'setManifestid(11, "456")');
    expect(opened, isEmpty);
  });

  for (final failure in ['rejected', 'exception', 'process snapshot']) {
    test('$failure does not turn a saved Lua into a failed save', () async {
      final file = await game();
      if (failure == 'rejected') openSuccess = false;
      if (failure == 'exception') openError = StateError('fixture URI failure');
      if (failure == 'process snapshot') {
        processError = StateError('fixture process failure');
      }
      final result = await library.saveLua(10, 'setManifestid(11, "456")');
      expect(result.status, LuaValidationStatus.failed);
      expect(result.error, isNotNull);
      expect(await file.readAsString(), 'setManifestid(11, "456")');
      if (failure == 'process snapshot') expect(opened, isEmpty);
    });
  }

  test('rapid target changes share a request after the debounce', () async {
    await game();
    final waits = <Completer<void>>[];
    delay = (duration) {
      expect(duration, greaterThanOrEqualTo(const Duration(milliseconds: 500)));
      final wait = Completer<void>();
      waits.add(wait);
      return wait.future;
    };
    final first = library.requestValidationAfterLuaChange(
      10,
      'setManifestid(11,"123")',
      'setManifestid(11,"456")',
    );
    final second = library.requestValidationAfterLuaChange(
      10,
      'setManifestid(11,"456")',
      'setManifestid(11,"789")',
    );
    waits.first.complete();
    await Future<void>.delayed(Duration.zero);
    expect(waits, hasLength(2));
    expect(opened, isEmpty);
    waits.last.complete();
    expect((await first).status, LuaValidationStatus.requested);
    expect((await second).status, LuaValidationStatus.requested);
    expect(opened, hasLength(1));
  });

  test(
    'reverting target during debounce cancels the pending request',
    () async {
      await game();
      final wait = Completer<void>();
      delay = (_) => wait.future;
      final first = library.requestValidationAfterLuaChange(
        10,
        'setManifestid(11,"123")',
        'setManifestid(11,"456")',
      );
      final second = library.requestValidationAfterLuaChange(
        10,
        'setManifestid(11,"456")',
        'setManifestid(11,"123")',
      );
      wait.complete();
      expect((await first).status, LuaValidationStatus.notNeeded);
      expect((await second).status, LuaValidationStatus.notNeeded);
      expect(opened, isEmpty);
    },
  );

  test('cancelling automatic request does not throw', () async {
    await game();
    final wait = Completer<void>();
    delay = (_) => wait.future;
    final progress = TaskProgress('fixture', 'fixture');
    final task = TaskContext(progress, () {});
    final pending = library.requestValidationAfterLuaChange(
      10,
      'setManifestid(11,"123")',
      'setManifestid(11,"456")',
      task: task,
    );
    progress.cancellationRequested = true;
    wait.complete();
    expect((await pending).status, LuaValidationStatus.notNeeded);
    expect(opened, isEmpty);
  });

  test(
    'dedicated mode launches injector before verification URI',
    () async {
      await game();
      final dedicatedRoot = p.join(fixture.path, 'dedicated');
      await write(p.join(dedicatedRoot, 'OpenSteamTool.dll'), 'fixture');
      await write(p.join(steam.path, 'steam.exe'), 'fixture');
      final appRoot = p.join(fixture.path, 'runtime');
      final helper = await write(
        p.join(appRoot, 'dedicated_steam_launcher.exe'),
        'fixture',
      );
      final calls = <String>[];
      library.dispose();
      library = LibraryService(
        paths: paths,
        settings: settings,
        dedicatedRoot: dedicatedRoot,
        dedicatedLauncher: DedicatedSteamLauncher(
          executable: p.join(appRoot, 'fl_steam_lua.exe'),
          runner: (executable, arguments) async {
            calls.add(executable);
            return ProcessResult(1, 0, '', '');
          },
        ),
        processRunner: (_, _) async => ProcessResult(1, 0, '', ''),
        processSnapshotReader: () async => [],
        uriOpener: (uri) async {
          calls.add(uri.toString());
          return true;
        },
      );
      await settings.set(
        'kernelInstallMode',
        KernelInstallMode.dedicatedDirectory.name,
      );
      await library.scan();
      await library.validateGameFiles(10);
      expect(calls, [helper.path, 'steam://validate/10']);
    },
    skip: !Platform.isWindows,
  );
}
