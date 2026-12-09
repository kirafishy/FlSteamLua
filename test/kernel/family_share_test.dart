import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/resource_coordinator.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/kernel/kernel_config.dart';
import 'package:fl_steam_lua/features/kernel/kernel_service.dart';
import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  late Directory steam;
  late Directory dedicated;
  late SettingsStore settings;
  late KernelService service;

  Future<void> install(String? version, {Directory? root}) async {
    final directory = root ?? steam;
    await directory.create(recursive: true);
    await File(p.join(directory.path, 'OpenSteamTool.dll')).writeAsBytes([
      255,
      255,
      255,
      255,
      0,
      0,
      0,
      0,
      ...ascii.encode(version ?? 'unknown'),
      0,
    ]);
    await service.refreshInstallation();
  }

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('flsteamlua-family-share-');
    steam = await Directory(p.join(temp.path, 'Steam')).create();
    dedicated = Directory(p.join(temp.path, 'dedicated'));
    final paths = AppPaths(p.join(temp.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('steamPath', steam.path);
    service = KernelService(
      paths: paths,
      settings: settings,
      dedicatedRoot: dedicated.path,
      isSteamRunning: () async => false,
      client: MockClient((_) async => throw StateError('Unexpected request')),
    );
    await service.loadLocal();
  });

  tearDown(() async {
    service.dispose();
    settings.dispose();
    await temp.delete(recursive: true);
  });

  test(
    'missing configuration defaults to disabled without creating a file',
    () async {
      final value = await service.readFamilyShareSettings();
      expect(value.enabled, isFalse);
      expect(value.appIds, isEmpty);
      expect(await KernelConfig(steam.path).file.exists(), isFalse);
    },
  );

  test('reads an explicit list without implicitly enabling it', () async {
    await KernelConfig(steam.path).file
        .writeAsString('[family_share]\nappids = [570, 730, 570, 16777215]\n');
    final value = await service.readFamilyShareSettings();
    expect(value.enabled, isFalse);
    expect(value.appIds, [570, 730, 16777215]);
  });

  test('toggle preserves list and unrelated settings and comments', () async {
    await install('1.5.8');
    final file = KernelConfig(steam.path).file;
    await file.writeAsString('''# User configuration
[manifest]
url = "steamrun" # keep this comment
[family_share]
enabled = false # simultaneous play
appids = [
  570,
  730,
]
extra = "untouched"
[lua]
paths = ['D:\\Games\\Lua']
''');
    var changes = 0;
    service.addListener(() => changes++);
    final original = await service.readFamilyShareSettings();
    await service.saveFamilyShareSettings(original.copyWith(enabled: true));
    final enabled = await service.readFamilyShareSettings();
    expect(enabled.enabled, isTrue);
    expect(enabled.appIds, [570, 730]);
    await service.saveFamilyShareSettings(enabled.copyWith(enabled: false));
    final disabled = await service.readFamilyShareSettings();
    expect(disabled.enabled, isFalse);
    expect(disabled.appIds, [570, 730]);
    final text = await file.readAsString();
    expect(text, contains('# User configuration'));
    expect(text, contains('# keep this comment'));
    expect(text, contains('# simultaneous play'));
    expect(text, contains('extra = "untouched"'));
    expect(KernelConfig.decode(text)['lua']['paths'], [r'D:\Games\Lua']);
    expect(changes, 2);
  });

  test(
    'adding and removing entries round-trips an empty enabled list',
    () async {
      await install('1.5.8');
      await service.saveFamilyShareSettings(
        KernelFamilyShareSettings(enabled: true, appIds: [570, 730, 570]),
      );
      final initial = await service.readFamilyShareSettings();
      expect(initial.appIds, [570, 730]);
      await service.saveFamilyShareSettings(initial.copyWith(appIds: [730]));
      expect((await service.readFamilyShareSettings()).appIds, [730]);
      await service.saveFamilyShareSettings(initial.copyWith(appIds: []));
      final empty = await service.readFamilyShareSettings();
      expect(empty.enabled, isTrue);
      expect(empty.appIds, isEmpty);
    },
  );

  for (final source in [
    'family_share = "invalid"\n',
    '[family_share]\nenabled = "true"\n',
    '[family_share]\nappids = 570\n',
    '[family_share]\nappids = ["570"]\n',
    '[family_share]\nappids = [570.0]\n',
    '[family_share]\nappids = [0]\n',
    '[family_share]\nappids = [-1]\n',
    '[family_share]\nappids = [480]\n',
    '[family_share]\nappids = [16777216]\n',
  ]) {
    test('rejects invalid persisted configuration: ${source.trim()}', () async {
      await install('1.5.8');
      final file = KernelConfig(steam.path).file;
      await file.writeAsString(source);
      await expectLater(
        service.readFamilyShareSettings(),
        throwsFormatException,
      );
      await expectLater(
        service.saveFamilyShareSettings(
          KernelFamilyShareSettings(enabled: true, appIds: [570]),
        ),
        throwsFormatException,
      );
      expect(await file.readAsString(), source);
    });
  }

  test('invalid TOML is left intact when saving', () async {
    await install('1.5.8');
    final file = KernelConfig(steam.path).file;
    const source = '[family_share]\nappids = [570';
    await file.writeAsString(source);
    await expectLater(
      service.saveFamilyShareSettings(KernelFamilyShareSettings()),
      throwsA(isA<Exception>()),
    );
    expect(await file.readAsString(), source);
  });

  test(
    'requires an installed kernel with a known version at least 1.5.8',
    () async {
      expect(service.supportsFamilySharing, isFalse);
      await expectLater(
        service.saveFamilyShareSettings(KernelFamilyShareSettings()),
        throwsStateError,
      );
      for (final version in [null, '1.5.7', '1.5.7.9']) {
        await install(version);
        expect(service.supportsFamilySharing, isFalse, reason: '$version');
        await expectLater(
          service.saveFamilyShareSettings(KernelFamilyShareSettings()),
          throwsStateError,
        );
        expect(await KernelConfig(steam.path).file.exists(), isFalse);
      }
      for (final version in ['1.5.8', 'v1.5.8', '1.5.8.1', '1.5.10', '2.0.0']) {
        await install(version);
        expect(service.supportsFamilySharing, isTrue, reason: version);
        await service.saveFamilyShareSettings(
          KernelFamilyShareSettings(enabled: true, appIds: [570]),
        );
      }
    },
  );

  test('uses only the selected dedicated installation configuration', () async {
    final steamFile = KernelConfig(steam.path).file;
    const steamSource = '[family_share]\nenabled = false\nappids = [570]\n';
    await steamFile.writeAsString(steamSource);
    await settings.set(
      'kernelInstallMode',
      KernelInstallMode.dedicatedDirectory.name,
    );
    await install('1.5.8', root: dedicated);
    expect((await service.readFamilyShareSettings()).appIds, isEmpty);
    await service.saveFamilyShareSettings(
      KernelFamilyShareSettings(enabled: true, appIds: [730]),
    );
    final value = await service.readFamilyShareSettings();
    expect(value.enabled, isTrue);
    expect(value.appIds, [730]);
    expect(KernelConfig(dedicated.path).readSync()['family_share']['appids'], [
      730,
    ]);
    expect(await steamFile.readAsString(), steamSource);
  });

  test(
    'a queued family write cannot recreate a relocated kernel root',
    () async {
      await install('1.5.8');
      final file = KernelConfig(steam.path).file;
      const source = '[family_share]\nenabled = false\nappids = [570]\n';
      await file.writeAsString(source);
      final originalController = service.familySharing;
      await originalController.load();
      final gate = Completer<void>();
      final blocking = ResourceCoordinator.shared.run([
        ResourceAccess.write(ResourceScope.file(file.path)),
      ], () => gate.future);
      final rejected = expectLater(
        originalController.setEnabled(true),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            localizationsFor(settings.language).kernelInstallationChanged,
          ),
        ),
      );
      final moved = Directory(p.join(temp.path, 'relocated-steam'));
      try {
        await steam.rename(moved.path);
        await settings.set('steamPath', moved.path);
        await service.refreshInstallation();
        expect(service.familySharing, isNot(same(originalController)));
      } finally {
        gate.complete();
        await Future.wait([blocking, rejected]);
      }
      expect(await Directory(steam.path).exists(), isFalse);
      expect(await KernelConfig(moved.path).file.readAsString(), source);
      expect((await service.readFamilyShareSettings()).enabled, isFalse);
      expect(originalController.errorFor('enabled'), isA<StateError>());
    },
  );
}
