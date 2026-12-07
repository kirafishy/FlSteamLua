import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/resource_coordinator.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _Library extends LibraryService {
  _Library({required super.paths, required super.settings});

  final entered = Completer<void>();
  Completer<void>? firstGate;
  Object? firstFailure;
  int saves = 0;

  @override
  Future<SteamUpdateControlSettings> persistSteamUpdateControl(
    String root, {
    bool? disableUpdateCheck,
    bool? disableForcedUpdate,
  }) async {
    saves++;
    if (saves == 1) {
      entered.complete();
      await firstGate?.future;
      if (firstFailure case final failure?) throw failure;
    }
    return super.persistSteamUpdateControl(
      root,
      disableUpdateCheck: disableUpdateCheck,
      disableForcedUpdate: disableForcedUpdate,
    );
  }
}

void main() {
  late Directory temporary;
  late Directory steam;
  late AppPaths paths;
  late SettingsStore settings;
  late _Library library;
  late File config;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('steam-update-control-');
    steam = await Directory(p.join(temporary.path, 'Steam')).create();
    config = await File(p.join(steam.path, 'Steam.cfg'))
        .writeAsString('OtherSetting=keep\n');
    paths = AppPaths(p.join(temporary.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('steamPath', steam.path);
    library = _Library(paths: paths, settings: settings);
    await library.readSteamUpdateControl();
  });

  tearDown(() async {
    final gate = library.firstGate;
    if (gate != null && !gate.isCompleted) gate.complete();
    await library.operations.idle;
    library.firstFailure = null;
    await library.setSteamUpdateControl(const SteamUpdateControlSettings());
    library.dispose();
    settings.dispose();
    await temporary.delete(recursive: true);
  });

  test('Steam update targets respond while the real config resource waits and independent choices are preserved', () async {
    final state = library.steamUpdateControl;
    final gate = Completer<void>();
    final blocker = library.operations.run([
      ResourceAccess.write(ResourceScope.file(config.path)),
    ], () => gate.future);
    final first = state.disableUpdateCheck.set(true);
    final other = state.disableForcedUpdate.set(true);
    try {
      expect(state.disableUpdateCheck.value, isTrue);
      expect(state.disableUpdateCheck.confirmed, isFalse);
      expect(state.disableForcedUpdate.value, isTrue);
      expect(state.disableForcedUpdate.confirmed, isFalse);
      expect(library.saves, 0);
      expect(await config.readAsString(), 'OtherSetting=keep\n');

      gate.complete();
      await blocker;
      await first;
      await other;
      expect(state.confirmed?.disableUpdateCheck, isTrue);
      expect(state.confirmed?.disableForcedUpdate, isTrue);
      expect(library.saves, 2);
      final source = await config.readAsString();
      expect(source, contains('OtherSetting=keep'));
      expect(source, contains('BootStrapperInhibitAll=enable'));
      expect(source, contains('BootStrapperForceSelfUpdate=disable'));
    } finally {
      if (!gate.isCompleted) gate.complete();
      await blocker;
      await Future.wait([first, other]);
    }
  });

  test('failed earlier Steam update choice preserves the newer target and another field', () async {
    const failure = FileSystemException('Steam.cfg commit denied');
    final gate = Completer<void>();
    library
      ..firstGate = gate
      ..firstFailure = failure;
    final state = library.steamUpdateControl;
    final first = state.disableUpdateCheck.set(true);
    final rejected = expectLater(first, throwsA(same(failure)));
    await library.entered.future;
    final later = state.disableUpdateCheck.set(false);
    final other = state.disableForcedUpdate.set(true);
    expect(state.disableUpdateCheck.value, isFalse);
    expect(state.disableForcedUpdate.value, isTrue);
    expect(state.confirmed?.disableUpdateCheck, isFalse);
    gate.complete();
    await rejected;
    await later;
    await other;

    expect(state.disableUpdateCheck.value, isFalse);
    expect(state.disableUpdateCheck.error, isNull);
    expect(state.disableForcedUpdate.value, isTrue);
    expect(state.disableForcedUpdate.confirmed, isTrue);
    expect(library.saves, 3);
  });

  test('a failed latest Steam update choice returns to the confirmed value with its concrete error', () async {
    const failure = FileSystemException('Steam.cfg readonly denied');
    final gate = Completer<void>();
    library
      ..firstGate = gate
      ..firstFailure = failure;
    final state = library.steamUpdateControl;
    final write = state.disableUpdateCheck.set(true);
    final rejected = expectLater(write, throwsA(same(failure)));
    await library.entered.future;
    expect(state.disableUpdateCheck.value, isTrue);
    expect(state.disableUpdateCheck.confirmed, isFalse);
    gate.complete();
    await rejected;

    expect(state.disableUpdateCheck.value, isFalse);
    expect(state.disableUpdateCheck.confirmed, isFalse);
    expect(state.disableUpdateCheck.error, same(failure));
    expect(state.disableForcedUpdate.value, isFalse);
    expect(await config.readAsString(), 'OtherSetting=keep\n');
  });

  test('queued Steam update work rejects a changed Steam root before writing the previous file', () async {
    final original = library.steamUpdateControl;
    final gate = Completer<void>();
    final blocker = library.operations.run([
      ResourceAccess.write(ResourceScope.file(config.path)),
    ], () => gate.future);
    final save = original.disableUpdateCheck.set(true);
    final rejected = expectLater(save, throwsStateError);
    try {
      await settings.set('steamPath', p.join(temporary.path, 'OtherSteam'));
      expect(library.steamUpdateControl, isNot(same(original)));
      gate.complete();
      await blocker;
      await rejected;

      expect(original.disableUpdateCheck.value, isFalse);
      expect(original.disableUpdateCheck.confirmed, isFalse);
      expect(library.saves, 0);
      expect(await config.readAsString(), 'OtherSetting=keep\n');
    } finally {
      if (!gate.isCompleted) gate.complete();
      await blocker;
      await rejected;
      await settings.set('steamPath', steam.path);
    }
  });
}
