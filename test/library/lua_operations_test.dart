import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/resource_coordinator.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/recording_library.dart';

class _LuaCommit {
  _LuaCommit(this.appId, this.enabled);
  final int appId;
  final bool enabled;
  final finished = Completer<void>();
}

class _GatedLibrary extends RecordingLibrary {
  _GatedLibrary({required super.paths, required super.settings});
  final commits = <_LuaCommit>[];
  final changes = StreamController<void>.broadcast(sync: true);
  bool _finishAccepted = false;

  void finishAccepted() {
    _finishAccepted = true;
    for (final commit in commits) {
      if (!commit.finished.isCompleted) commit.finished.complete();
    }
  }

  Future<void> waitForCommits(int count) async {
    while (commits.length < count) {
      await changes.stream.first;
    }
  }

  @override
  Future<void> persistLuaEnabled(int appId, bool enabled) async {
    final commit = _LuaCommit(appId, enabled);
    commits.add(commit);
    changes.add(null);
    if (_finishAccepted) commit.finished.complete();
    await commit.finished.future;
    entries = [
      for (final game in entries)
        if (game.appId == appId) game.copyWith(luaEnabled: enabled) else game,
    ];
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(changes.close());
    super.dispose();
  }
}

void main() {
  late Directory directory;
  late AppPaths paths;
  late SettingsStore settings;
  late _GatedLibrary library;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('lua-operations-');
    paths = AppPaths(p.join(directory.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('steamPath', p.join(directory.path, 'steam'));
    library = _GatedLibrary(paths: paths, settings: settings)
      ..entries = [
        for (final appId in [10, 20])
          GameEntry(
            appId: appId,
            name: 'Game $appId',
            luaPath: p.join(
              directory.path,
              'steam',
              'config',
              'lua',
              '$appId.lua',
            ),
          ),
      ];
  });

  tearDown(() async {
    library.finishAccepted();
    await ResourceCoordinator.shared.idle;
    library.dispose();
    settings.dispose();
    await directory.delete(recursive: true);
  });

  test('independent Lua resources execute while same AppID keeps its latest target', () async {
    final first = library.toggleLua(10, false);
    final second = library.toggleLua(10, true);
    final other = library.toggleLua(20, false);
    await library.waitForCommits(2);

    expect(library.commits.map((commit) => (commit.appId, commit.enabled)), [
      (10, false),
      (20, false),
    ]);
    expect(library.luaEnabledState(10).value, isTrue);
    expect(library.luaEnabledState(10).confirmed, isTrue);
    expect(library.luaEnabledState(10).isPending, isTrue);
    expect(library.luaEnabledState(20).value, isFalse);

    library.commits[1].finished.complete();
    await other;
    expect(library.luaEnabledState(20).confirmed, isFalse);
    expect(library.luaEnabledState(10).isPending, isTrue);

    library.commits.first.finished.complete();
    await first;
    await library.waitForCommits(3);
    expect(library.luaEnabledState(10).confirmed, isFalse);
    expect(library.luaEnabledState(10).value, isTrue);
    library.commits.last.finished.complete();
    await second;
    expect(library.luaEnabledState(10).confirmed, isTrue);
    expect(library.luaEnabledState(10).isPending, isFalse);
  });

  test('a failed older write preserves the accepted newer choice and concrete error', () async {
    const failure = FileSystemException('held Lua write failed');
    final first = library.toggleLua(10, false);
    final failed = expectLater(first, throwsA(same(failure)));
    final second = library.toggleLua(10, true);
    await library.waitForCommits(1);
    library.commits.first.finished.completeError(failure);
    await failed;
    await library.waitForCommits(2);

    expect(library.luaEnabledState(10).value, isTrue);
    expect(library.luaEnabledState(10).confirmed, isTrue);
    expect(library.luaEnabledState(10).error, same(failure));
    library.commits.last.finished.complete();
    await second;
    expect(library.luaEnabledState(10).error, isNull);
    expect(library.luaEnabledState(10).isPending, isFalse);
  });

  test('a failed latest write rolls back to confirmed state without touching another game', () async {
    final first = library.toggleLua(10, false);
    final failed = expectLater(first, throwsA(isA<FileSystemException>()));
    final other = library.toggleLua(20, false);
    await library.waitForCommits(2);
    library.commits.first.finished.completeError(
      const FileSystemException('Lua denied'),
    );
    await failed;
    expect(library.luaEnabledState(10).value, isTrue);
    expect(library.luaEnabledState(20).value, isFalse);
    expect(library.luaEnabledState(20).isPending, isTrue);
    library.commits.last.finished.complete();
    await other;
  });

  test(
    'queued work keeps its accepted kernel root when the selected root changes',
    () async {
      final oldRoot = Directory(p.join(directory.path, 'old-steam'));
      final newRoot = Directory(p.join(directory.path, 'new-steam'));
      Future<File> lua(Directory root) async {
        final file = File(p.join(root.path, 'config', 'lua', '10.lua'));
        await file.parent.create(recursive: true);
        return file.writeAsString('addappid(10)');
      }

      final oldLua = await lua(oldRoot);
      final newLua = await lua(newRoot);
      await settings.set('steamPath', oldRoot.path);
      final actual = LibraryService(paths: paths, settings: settings);
      final gate = Completer<void>();
      Future<void>? blocker;
      Future<void>? toggle;
      try {
        await actual.scan();
        blocker = actual.withLuaResources([10], () => gate.future);
        final oldState = actual.luaEnabledState(10);
        toggle = actual.toggleLua(10, false);
        expect(oldState.value, isFalse);
        await settings.set('steamPath', newRoot.path);
        await actual.scan();
        expect(actual.luaEnabledState(10), isNot(same(oldState)));
        expect(actual.games.single.luaPath, newLua.path);

        gate.complete();
        await blocker;
        await toggle;
        expect(await oldLua.exists(), isFalse);
        expect(
          await File(p.join(oldLua.parent.path, 'Disable', '10.lua')).exists(),
          isTrue,
        );
        expect(await newLua.exists(), isTrue);
        expect(actual.games.single.luaEnabled, isTrue);
        expect(actual.games.single.luaPath, newLua.path);
        expect(oldState.confirmed, isFalse);
      } finally {
        if (!gate.isCompleted) gate.complete();
        await blocker;
        await toggle;
        actual.dispose();
      }
    },
  );

  test('a storage relocation rejects queued Lua work before it can recreate an old directory', () async {
    final gate = Completer<void>();
    final migration = ResourceCoordinator.shared.run([
      ResourceAccess.write(ResourceScope.application()),
    ], () => gate.future);
    final oldStorage = paths.root;
    final toggle = library.toggleLua(10, false);
    final failed = expectLater(toggle, throwsStateError);
    expect(library.luaEnabledState(10).value, isFalse);
    paths.configureBasePath(p.join(directory.path, 'moved-storage'));
    gate.complete();
    await migration;
    await failed;

    expect(paths.root, isNot(oldStorage));
    expect(library.commits, isEmpty);
    expect(library.luaEnabledState(10).value, isTrue);
    expect(library.luaEnabledState(10).isPending, isFalse);
    expect(
      await Directory(p.join(oldStorage, 'config', 'lua')).exists(),
      isFalse,
    );
  });
}
