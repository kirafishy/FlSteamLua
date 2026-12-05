import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/patching/online_fix_config.dart';
import 'package:fl_steam_lua/features/patching/patching_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  const source =
      '\uFEFF; preserve this\r\n[Main]\r\n'
      'RealAppId=123\r\nFakeAppId=480\r\n#Language=english\r\n'
      'CustomField=unchanged\r\n';
  final configPath = p.join('Binaries', 'Win64', 'oNlInEfIx.InI');
  late Directory temporary;
  late Directory game;
  late AppPaths paths;
  late SettingsStore settings;
  late PatchingService patching;
  late PatchTarget target;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('online-fix-config-');
    game = await Directory(p.join(temporary.path, 'game')).create();
    paths = AppPaths(p.join(temporary.path, 'app'));
    settings = SettingsStore(paths);
    patching = PatchingService(paths: paths, settings: settings);
    target = PatchTarget(appId: 123, directory: game.path, gameVersion: '100');
  });

  tearDown(() async {
    settings.dispose();
    await temporary.delete(recursive: true);
  });

  Future<PatchInstallResult> install({
    String kind = 'fix',
    bool withConfig = true,
    String downloadId = 'online-fix',
  }) async => patching.executeInstall(
    await patching.prepareFiles(
      target,
      {
        if (withConfig) configPath: Uint8List.fromList(utf8.encode(source)),
        'api.dll': Uint8List.fromList(utf8.encode('patch')),
      },
      downloadId: downloadId,
      kind: kind,
    ),
  );

  Future<String> read() => File(p.join(game.path, configPath)).readAsString();

  String translated(String text) =>
      updateOnlineFixLanguage(text, enabled: true, value: 'schinese');

  for (final kind in ['fix', 'local']) {
    test('$kind configuration saves and uninstall restores original', () async {
      final original = File(p.join(game.path, configPath));
      await original.parent.create(recursive: true);
      await original.writeAsString('pre-patch original');
      final installed = await install(kind: kind);
      final snapshot = await patching.loadOnlineFixConfiguration(
        target,
        installed.installation.id,
      );
      expect(snapshot.files, {configPath: source});
      final updated = translated(snapshot.files[configPath]!);
      expect(
        await patching.saveOnlineFixConfiguration(snapshot, {
          configPath: updated,
        }),
        isFalse,
      );
      expect(await read(), updated.substring(1));
      expect(await original.readAsBytes(), utf8.encode(updated));
      final refreshed = await patching.loadOnlineFixConfiguration(
        target,
        installed.installation.id,
      );
      expect(refreshed.files[configPath], updated);
      final uninstall = await patching.prepareUninstall(
        target,
        installed.installation.id,
      );
      expect(uninstall.preservedFiles, isEmpty);
      await patching.executeUninstall(uninstall);
      expect(await read(), 'pre-patch original');
    });

    test('$kind installation requires an installed OnlineFix ini', () async {
      final missing = await install(
        kind: kind,
        withConfig: false,
        downloadId: 'without-config',
      );
      await expectLater(
        patching.loadOnlineFixConfiguration(target, missing.installation.id),
        throwsStateError,
      );
    });
  }

  test('external edits and untracked paths cannot be overwritten', () async {
    final installed = await install();
    final snapshot = await patching.loadOnlineFixConfiguration(
      target,
      installed.installation.id,
    );
    await expectLater(
      patching.saveOnlineFixConfiguration(snapshot, {
        '../outside.ini': 'invalid',
      }),
      throwsFormatException,
    );
    await File(p.join(game.path, configPath)).writeAsString('external edit');
    await expectLater(
      patching.saveOnlineFixConfiguration(snapshot, {
        configPath: translated(source),
      }),
      throwsA(isA<PatchPlanChangedException>()),
    );
    expect(await read(), 'external edit');
  });

  test(
    'changed manifest and overlapping ownership reject stale configuration',
    () async {
      final installed = await install();
      final snapshot = await patching.loadOnlineFixConfiguration(
        target,
        installed.installation.id,
      );
      await patching.executeInstall(
        await patching.prepareFiles(
          target,
          {configPath: Uint8List.fromList(utf8.encode('overlay'))},
          downloadId: 'overlay',
          kind: 'other',
        ),
      );
      await expectLater(
        patching.saveOnlineFixConfiguration(snapshot, {
          configPath: translated(source),
        }),
        throwsA(isA<PatchPlanChangedException>()),
      );
      await expectLater(
        patching.loadOnlineFixConfiguration(target, installed.installation.id),
        throwsStateError,
      );
      expect(await read(), 'overlay');
    },
  );

  test('failed configuration transaction restores file and manifest', () async {
    final installed = await install();
    final snapshot = await patching.loadOnlineFixConfiguration(
      target,
      installed.installation.id,
    );
    final manifest = File(p.join(game.path, managedPatchManifestFileName));
    final manifestBefore = await manifest.readAsBytes();
    final failing = PatchingService(
      paths: paths,
      settings: settings,
      transactionHook: (phase) async {
        if (phase == PatchTransactionPhase.beforeCommit) {
          throw const FileSystemException('injected');
        }
      },
    );
    await expectLater(
      failing.saveOnlineFixConfiguration(snapshot, {
        configPath: translated(source),
      }),
      throwsA(isA<FileSystemException>()),
    );
    expect(
      await File(p.join(game.path, configPath)).readAsBytes(),
      utf8.encode(source),
    );
    expect(await manifest.readAsBytes(), manifestBefore);
  });
}
