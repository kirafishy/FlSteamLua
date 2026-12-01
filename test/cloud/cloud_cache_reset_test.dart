import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/cloud/cloud_worker.dart';
import 'package:fl_steam_lua/features/library/process_observer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import '../support/windows_test_paths.dart';

void main() {
  late Directory temp;
  late AppPaths paths;
  late SettingsStore settings;
  late CloudService service;
  late String steam, core, repository;
  late File config;
  var running = false;

  Future<File> write(String path, String contents) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    return file.writeAsString(contents);
  }

  Future<List<File>> cacheFiles(String root) async => [
    for (final folder in ['storage', 'blobs', 'saves'])
      await write(
        p.join(root, 'cloud_redirect', folder, '123', '440', 'slot.sav'),
        '$folder cached progress',
      ),
  ];

  Future<void> reset(CloudCacheResetPlan plan, {TaskContext? context}) =>
      service.runMutation(
        () => service.resetLocalCache(plan, context: context),
      );

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('cloud-cache-reset-');
    final root = shortPathWhenAvailable(temp.path);
    steam = p.join(root, 'Steam 中文 space');
    core = steam;
    repository = p.join(root, 'Provider repository');
    paths = AppPaths(p.join(root, 'FlSteamLua'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('steamPath', steam);
    await settings.set('language', 'en');
    running = false;
    config = await write(
      p.join(root, 'CloudRedirect config', 'config.json'),
      jsonEncode({
        'provider': 'folder',
        'sync_path': repository,
        'sync_achievements': true,
        'sync_playtime': true,
        'parental_ignore_playtime': true,
        'auto_update_dll': false,
      }),
    );
    await Directory(steam).create(recursive: true);
    service = CloudService(
      paths: paths,
      settings: settings,
      configDirectory: config.parent.path,
      kernelRoot: () => core,
      credentialCodec: CredentialCodec(protect: (b) => b, unprotect: (b) => b),
      capabilityProbe: (_) async => const CloudPluginCapabilities(),
      processReader: () async => [
        if (running)
          RunningProcess(pid: 123, executablePath: p.join(steam, 'steam.exe')),
      ],
      client: MockClient((_) async => http.Response('offline', 503)),
    );
    await service.refresh(includeRemote: false);
  });

  tearDown(() async {
    await service.shutdown();
    service.dispose();
    settings.dispose();
    await temp.delete(recursive: true);
  });

  test('reset removes only plugin caches and preserves stored data', () async {
    final caches = await cacheFiles(steam);
    final retained = [
      config,
      await write(
        p.join(config.parent.path, 'gdrive.token.json'),
        'credential',
      ),
      await write(p.join(steam, 'cloud_redirect', 'config.json'), 'pin config'),
      await write(p.join(steam, 'cloud_redirect', 'stats', '123.bin'), 'stats'),
      await write(
        p.join(
          steam,
          'cloud_redirect',
          'conflicts',
          '123',
          '440',
          'slot.local',
        ),
        'unsynced conflict',
      ),
      await write(p.join(steam, 'cloud_redirect.dll'), 'plugin DLL'),
      await write(p.join(steam, 'config', 'stplug-in', '440.lua'), 'Lua'),
      await write(
        p.join(steam, 'userdata', '123', '440', 'remote', 'slot.sav'),
        'Steam save',
      ),
      await write(
        p.join(repository, '123', '440', 'slot.sav'),
        'provider save',
      ),
    ];
    final bytes = {
      for (final file in retained) file.path: await file.readAsBytes(),
    };
    await service.refresh();
    expect(
      service.saves.where((save) => save.location == CloudSaveLocation.cache),
      isNotEmpty,
    );

    final plan = await service.previewLocalCacheReset();
    expect(plan.roots, [p.join(steam, 'cloud_redirect')]);
    await reset(plan);

    for (final file in caches) {
      expect(await file.exists(), isFalse, reason: file.path);
    }
    for (final folder in ['storage', 'blobs', 'saves']) {
      expect(
        await Directory(p.join(steam, 'cloud_redirect', folder)).exists(),
        isFalse,
      );
    }
    for (final file in retained) {
      expect(await file.readAsBytes(), bytes[file.path], reason: file.path);
    }
    expect(
      service.saves.where((save) => save.location == CloudSaveLocation.cache),
      isEmpty,
    );
    expect(service.saves.single.path, p.join(repository, '123', '440'));
  });

  test('dedicated core reset clears Steam and worker caches once', () async {
    core = p.join(temp.path, 'Dedicated core 中文');
    final caches = [...await cacheFiles(steam), ...await cacheFiles(core)];
    final retained = await write(
      p.join(core, 'cloud_redirect', 'config.json'),
      'dedicated pin config',
    );
    final plan = await service.previewLocalCacheReset();
    expect(plan.roots.toSet(), {
      p.join(steam, 'cloud_redirect'),
      p.join(core, 'cloud_redirect'),
    });
    expect(plan.directories, hasLength(6));

    await reset(plan);

    for (final file in caches) {
      expect(await file.exists(), isFalse, reason: file.path);
    }
    expect(await retained.readAsString(), 'dedicated pin config');
  });

  test('Windows path aliases allow cache reset', () async {
    final caches = await cacheFiles(steam);
    final alias = windowsPathAlias(steam);
    expect(alias, isNot(steam));
    await settings.set('steamPath', alias);
    core = alias;

    await reset(await service.previewLocalCacheReset());

    for (final file in caches) {
      expect(await file.exists(), isFalse, reason: file.path);
    }
    expect(await config.exists(), isTrue);
  }, skip: !Platform.isWindows);

  test(
    'a stored folder using another Windows alias blocks reset',
    () async {
      final caches = await cacheFiles(steam);
      final alias = windowsPathAlias(steam);
      await settings.set('steamPath', alias);
      core = alias;
      final plan = await service.previewLocalCacheReset();
      await service.saveStorage(
        name: 'Same folder through another alias',
        kind: 'folder',
        values: {'folder': p.join(steam, 'cloud_redirect', 'storage')},
      );

      await expectLater(reset(plan), throwsA(isA<FileSystemException>()));

      for (final file in caches) {
        expect(await file.exists(), isTrue, reason: file.path);
      }
    },
    skip: !Platform.isWindows,
  );

  test('running Steam rejects reset before changing any cache', () async {
    final caches = await cacheFiles(steam);
    final plan = await service.previewLocalCacheReset();
    running = true;

    await expectLater(reset(plan), throwsA(isA<StateError>()));

    for (final file in caches) {
      expect(await file.exists(), isTrue, reason: file.path);
    }
    expect(service.busy, isFalse);
  });

  test('cancellation before mutation preserves every cache', () async {
    final caches = await cacheFiles(steam);
    final plan = await service.previewLocalCacheReset();
    final task = TaskProgress('cache-reset', 'reset cache')
      ..cancellationRequested = true;

    await expectLater(
      reset(plan, context: TaskContext(task, () {})),
      throwsA(isA<TaskCancelled>()),
    );

    for (final file in caches) {
      expect(await file.exists(), isTrue, reason: file.path);
    }
  });

  test('reset with absent cache directories is a repeatable no-op', () async {
    final before = await config.readAsBytes();

    await reset(await service.previewLocalCacheReset());
    await reset(await service.previewLocalCacheReset());

    expect(await config.readAsBytes(), before);
    expect(await Directory(p.join(steam, 'cloud_redirect')).exists(), isFalse);
    expect(service.busy, isFalse);
  });

  test(
    'a cache link added after preview preserves its target and other caches',
    () async {
      final outside = await write(
        p.join(temp.path, 'Separate save folder', 'slot.sav'),
        'preserve linked save',
      );
      final blob = await write(
        p.join(steam, 'cloud_redirect', 'blobs', 'keep.blob'),
        'untouched cache',
      );
      final plan = await service.previewLocalCacheReset();
      final link = Link(p.join(steam, 'cloud_redirect', 'storage'));
      await link.create(outside.parent.path);

      await expectLater(reset(plan), throwsA(isA<FileSystemException>()));

      expect(await outside.readAsString(), 'preserve linked save');
      expect(await blob.readAsString(), 'untouched cache');
      expect(await link.exists(), isTrue);
    },
  );

  for (final location in ['same', 'inside', 'parent']) {
    test('saved folder profile $location cache blocks reset', () async {
      final caches = await cacheFiles(steam);
      final cache = p.join(steam, 'cloud_redirect', 'storage');
      final folder = switch (location) {
        'inside' => p.join(cache, 'Folder repository'),
        'parent' => p.dirname(cache),
        _ => cache,
      };
      await service.saveStorage(
        name: 'Saved folder',
        kind: 'folder',
        values: {'folder': folder},
      );

      await expectLater(
        service.previewLocalCacheReset(),
        throwsA(isA<FileSystemException>()),
      );

      for (final file in caches) {
        expect(await file.exists(), isTrue, reason: file.path);
      }
    });
  }

  test('active folder path overlapping cache blocks reset', () async {
    final caches = await cacheFiles(steam);
    final values =
        jsonDecode(await config.readAsString()) as Map<String, dynamic>;
    values['sync_path'] = p.join(steam, 'cloud_redirect', 'storage');
    await config.writeAsString(jsonEncode(values));
    await service.refreshStatus();

    await expectLater(
      service.previewLocalCacheReset(),
      throwsA(isA<FileSystemException>()),
    );

    for (final file in caches) {
      expect(await file.exists(), isTrue, reason: file.path);
    }
  });

  test('changed installation root invalidates the reviewed plan', () async {
    final caches = await cacheFiles(steam);
    final plan = await service.previewLocalCacheReset();
    core = p.join(temp.path, 'Changed core');
    await Directory(core).create();

    await expectLater(reset(plan), throwsA(isA<StateError>()));

    for (final file in caches) {
      expect(await file.exists(), isTrue, reason: file.path);
    }
  });
}
