import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/patching/goldberg_config.dart';
import 'package:fl_steam_lua/features/patching/patching_service.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temporary;
  late Directory game;
  late PatchingService patching;
  PatchTarget target() =>
      PatchTarget(appId: 123, directory: game.path, gameVersion: '100');
  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('flsteam-goldberg-test-');
    game = await Directory(p.join(temporary.path, 'game')).create();
    final paths = AppPaths(p.join(temporary.path, 'app'));
    patching = PatchingService(paths: paths, settings: SettingsStore(paths));
  });
  tearDown(() async => temporary.delete(recursive: true));

  test(
    'Goldberg settings preserve comments unknown INI and extra JSON fields',
    () async {
      final folder = await Directory(
        p.join(game.path, 'steam_settings'),
      ).create();
      await File(p.join(folder.path, 'configs.user.ini')).writeAsString(
        '# user comment\n[user::general]\nfuture_key=keep\naccount_name=Old\n',
      );
      await File(
        p.join(folder.path, 'achievements.json'),
      ).writeAsString('[{"name":"A","future":42}]');
      final service = GoldbergConfigService(patching);
      final loaded = await service.load(game.path);
      loaded.config.accountName = 'New';
      loaded.config.appId = '123';
      loaded.config.dlcIds = [22, 23, 22];
      await service.save(target(), loaded.config);
      final text = await File(
        p.join(folder.path, 'configs.user.ini'),
      ).readAsString();
      expect(text, contains('# user comment'));
      expect(text, contains('future_key=keep'));
      expect(text, contains('account_name=New'));
      final reloaded = await service.load(game.path);
      expect(reloaded.config.achievements.single['future'], 42);
      expect(reloaded.config.dlcIds, [22, 23]);
      final zip = p.join(temporary.path, 'config.zip');
      await service.exportZip(game.path, zip);
      expect(
        (await readArchiveFiles(zip)).keys,
        contains(p.join('steam_settings', 'configs.user.ini')),
      );
    },
  );

  test(
    'Goldberg rejects INI injection and invalid port without writing',
    () async {
      final service = GoldbergConfigService(patching);
      final config = GoldbergConfig(accountName: 'bad\nkey=value');
      await expectLater(
        service.save(target(), config),
        throwsA(isA<FormatException>()),
      );
      config.accountName = 'okay';
      config.listenPort = 99999;
      await expectLater(
        service.save(target(), config),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test(
    'nested configurations update one record and restore originals',
    () async {
      final apiDirectory = p.join('Binaries', 'Win64');
      final folder = await Directory(
        p.join(game.path, apiDirectory, 'steam_settings'),
      ).create(recursive: true);
      final original = File(p.join(folder.path, 'configs.user.ini'));
      await original.writeAsString('[user::general]\naccount_name=Original\n');
      final service = GoldbergConfigService(patching);
      final config = GoldbergConfig(appId: '123', accountName: 'First');
      await service.save(target(), config, apiDirectory: apiDirectory);
      config.accountName = 'Second';
      await service.save(target(), config, apiDirectory: apiDirectory);
      expect(
        (await service.load(
          p.join(game.path, apiDirectory),
        )).config.accountName,
        'Second',
      );
      expect(
        await Directory(p.join(game.path, 'steam_settings')).exists(),
        isFalse,
      );
      final installed = await patching.installedPatches(game.path, appId: 123);
      expect(installed, hasLength(1));
      expect(installed.single.kind, 'goldbergConfig');
      await patching.executeUninstall(
        await patching.prepareUninstall(target(), installed.single.id),
      );
      expect(
        await original.readAsString(),
        '[user::general]\naccount_name=Original\n',
      );
      expect(
        await File(p.join(folder.path, 'steam_appid.txt')).exists(),
        isFalse,
      );
    },
  );

  test(
    'exported configuration imports at the selected API directory',
    () async {
      final service = GoldbergConfigService(patching);
      final apiDirectory = p.join('Binaries', 'Win64');
      final folder = await Directory(
        p.join(game.path, 'steam_settings'),
      ).create();
      await File(p.join(folder.path, 'steam_appid.txt')).writeAsString('123');
      await File(
        p.join(folder.path, 'configs.user.ini'),
      ).writeAsString('[user::general]\naccount_name=Imported\n');
      final zip = p.join(temporary.path, 'export.zip');
      await service.exportZip(game.path, zip);
      final plan = await service.prepareImport(
        target(),
        zip,
        apiDirectory: apiDirectory,
      );
      await patching.executeInstall(plan);
      expect(
        (await service.load(
          p.join(game.path, apiDirectory),
        )).config.accountName,
        'Imported',
      );
      expect(
        plan.preview.addedFiles,
        contains(p.join(apiDirectory, 'steam_settings', 'configs.user.ini')),
      );
    },
  );

  test(
    'configuration import rejects another game and unrelated files',
    () async {
      final service = GoldbergConfigService(patching);
      for (final entry in {
        'steam_appid.txt': '456',
        'api.dll': 'payload',
      }.entries) {
        final archive = Archive()
          ..addFile(
            ArchiveFile.string('steam_settings/${entry.key}', entry.value),
          );
        final file = File(p.join(temporary.path, 'invalid.zip'));
        await file.writeAsBytes(ZipEncoder().encode(archive));
        await expectLater(
          service.prepareImport(target(), file.path),
          throwsA(isA<FormatException>()),
        );
      }
      expect(
        await Directory(p.join(game.path, 'steam_settings')).exists(),
        isFalse,
      );
    },
  );

  test(
    'editing an imported configuration preserves achievement images',
    () async {
      final service = GoldbergConfigService(patching);
      final archive = Archive()
        ..addFile(ArchiveFile.string('steam_settings/steam_appid.txt', '123'))
        ..addFile(
          ArchiveFile.string(
            'steam_settings/achievements.json',
            '[{"name":"test","icon":"achievement_images/icon.png"}]',
          ),
        )
        ..addFile(
          ArchiveFile.string(
            'steam_settings/achievement_images/icon.png',
            'image-data',
          ),
        );
      final file = File(p.join(temporary.path, 'images.zip'));
      await file.writeAsBytes(ZipEncoder().encode(archive));
      await patching.executeInstall(
        await service.prepareImport(target(), file.path),
      );
      final loaded = await service.load(game.path);
      loaded.config.accountName = 'Changed';
      await service.save(target(), loaded.config);
      expect(
        await File(
          p.join(game.path, 'steam_settings', 'achievement_images', 'icon.png'),
        ).readAsString(),
        'image-data',
      );
      expect(
        (await service.load(game.path)).config.achievements.single['icon'],
        'achievement_images/icon.png',
      );
      expect(await patching.installedPatches(game.path), hasLength(1));
    },
  );
}
