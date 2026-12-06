import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/features/patching/goldberg_capabilities.dart';
import 'package:fl_steam_lua/features/patching/goldberg_game_settings.dart';
import 'package:fl_steam_lua/features/patching/offline_patch_backup.dart';
import 'package:fl_steam_lua/features/patching/offline_patch_config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory fixture;
  late Directory game;
  late Directory templates;
  late GoldbergGameSettingsService service;

  File settingsFile(String relative, {String? location}) => File(
    p.joinAll([
      location ?? game.path,
      'steam_settings',
      ...p.posix.split(relative),
    ]),
  );

  Future<File> writeSettings(
    String relative,
    String text, {
    String? location,
  }) async {
    final file = settingsFile(relative, location: location);
    await file.parent.create(recursive: true);
    await file.writeAsString(text, encoding: utf8);
    return file;
  }

  Future<Map<String, String>> diskContents() async => {
    await for (final entity in game.list(recursive: true, followLinks: false))
      if (entity is File)
        p.relative(entity.path, from: game.path): base64Encode(
          await entity.readAsBytes(),
        ),
  };

  setUp(() async {
    final parent = Directory(
      p.join(
        Directory.current.path,
        '.temp',
        'offline-native',
        'generated-draft-tests',
      ),
    );
    await parent.create(recursive: true);
    fixture = (await parent.createTemp('case-')).absolute;
    game = await Directory(p.join(fixture.path, 'game')).create();
    templates = await Directory(
      p.join(fixture.path, 'steam_settings.EXAMPLE'),
    ).create();
    service = GoldbergGameSettingsService(
      packageTemplateDirectory: templates.path,
      backupDirectory: game.path,
    );
  });

  tearDown(() async => fixture.delete(recursive: true));

  test('generation preserves an existing draft interface selection', () async {
    await writeSettings('steam_interfaces.txt', 'SteamClient020\n');
    final loaded = await service.load(game.path);
    const draftText = 'SteamClient021\nSteamUser023\n';
    final draft = loaded.withDocument(
      loaded['steam_interfaces.txt'].withRawText(draftText),
    );
    final before = await diskContents();
    final staged = service.stageGeneratedInfo(
      draft,
      files: {'steam_interfaces.txt': 'SteamClient017\nSteamUser018\n'},
    );
    expect(staged.settings['steam_interfaces.txt'].rawText, draftText);
    expect(staged.changedPaths, isEmpty);
    expect(await diskContents(), before);
  });

  test(
    'generated INI fills missing DLC definitions in the current draft without writing files',
    () async {
      const original =
          '# Keep game notes\n[app::dlcs]\nunlock_all=0\n100=Local DLC name\n'
          '[custom]\ncustom_key=keep\n';
      final file = await writeSettings('configs.app.ini', original);
      final loaded = await service.load(game.path);
      final draftText = original.replaceFirst('Local DLC name', 'Unsaved name');
      final draft = loaded.withDocument(
        loaded['configs.app.ini'].withRawText(draftText),
      );
      final before = await diskContents();

      final staged = service.stageGeneratedInfo(
        draft,
        files: {
          'configs.app.ini':
              '[app::dlcs]\nunlock_all=1\n100=Remote DLC name\n200=New DLC\n',
        },
      );

      final merged = staged.settings['configs.app.ini'];
      expect(staged.changedPaths, {'configs.app.ini'});
      expect(merged.rawText, contains('# Keep game notes'));
      expect(merged.rawText, contains('unlock_all=0'));
      expect(merged.rawText, contains('100=Unsaved name'));
      expect(merged.rawText, contains('200=New DLC'));
      expect(merged.rawText, contains('custom_key=keep'));
      expect(merged.rawText, isNot(contains('Remote DLC name')));
      expect(merged.originalText, original);
      expect(merged.isDirty, isTrue);
      expect(loaded['configs.app.ini'].rawText, original);
      expect(draft['configs.app.ini'].rawText, draftText);
      expect(await diskContents(), before);
      expect(await file.readAsString(encoding: utf8), original);
      expect(await File('${file.path}.bak').exists(), isFalse);
      expect(
        await File(OfflinePatchBackupStore(game.path).manifestPath).exists(),
        isFalse,
      );
    },
  );

  test(
    'generated JSON merges by name and item ID while keeping existing values and quantities',
    () async {
      final originals = {
        'achievements.json': jsonEncode([
          {
            'name': 'FIRST',
            'displayName': 'My achievement title',
            'icon': 'achievement_images/custom.png',
            'unknown': {'local': true},
          },
          {'name': 'LOCAL_ONLY', 'displayName': 'Keep local entry'},
        ]),
        'stats.json': jsonEncode([
          {'name': 'score', 'type': 'int', 'default': '7', 'custom': 'keep'},
        ]),
        'items.json': jsonEncode({
          '1001': {'name': 'Custom item', 'tradable': 'false', 'local': 'keep'},
        }),
        'default_items.json': jsonEncode({'1001': 7}),
      };
      for (final entry in originals.entries) {
        await writeSettings(entry.key, entry.value);
      }
      final loaded = await service.load(game.path);
      final before = await diskContents();
      final staged = service.stageGeneratedInfo(
        loaded,
        files: {
          'achievements.json': jsonEncode([
            {
              'name': 'FIRST',
              'displayName': 'Remote title',
              'description': 'Fill missing description',
              'icon': 'achievement_images/remote.png',
              'unknown': {'remote': true},
            },
            {'name': 'SECOND', 'displayName': 'New achievement'},
          ]),
          'stats.json': jsonEncode([
            {'name': 'score', 'type': 'float', 'default': '0', 'global': '0'},
            {'name': 'ratio', 'type': 'float', 'default': '1.5'},
          ]),
          'items.json': jsonEncode({
            '1001': {'name': 'Remote item', 'tradable': 'true', 'type': 'item'},
            '1002': {'name': 'New item', 'tradable': 'true'},
          }),
          'default_items.json': jsonEncode({'1001': 1, '1002': 1}),
        },
      );

      expect(staged.settings['achievements.json'].jsonValue, [
        {
          'name': 'FIRST',
          'displayName': 'My achievement title',
          'description': 'Fill missing description',
          'icon': 'achievement_images/custom.png',
          'unknown': {'local': true, 'remote': true},
        },
        {'name': 'LOCAL_ONLY', 'displayName': 'Keep local entry'},
        {'name': 'SECOND', 'displayName': 'New achievement'},
      ]);
      expect(staged.settings['stats.json'].jsonValue, [
        {
          'name': 'score',
          'type': 'int',
          'default': '7',
          'global': '0',
          'custom': 'keep',
        },
        {'name': 'ratio', 'type': 'float', 'default': '1.5'},
      ]);
      expect(staged.settings['items.json'].jsonValue, {
        '1001': {
          'name': 'Custom item',
          'tradable': 'false',
          'type': 'item',
          'local': 'keep',
        },
        '1002': {'name': 'New item', 'tradable': 'true'},
      });
      expect(staged.settings['default_items.json'].jsonValue, {
        '1001': 7,
        '1002': 1,
      });
      expect(staged.changedPaths, originals.keys.toSet());
      expect(await diskContents(), before);
      for (final entry in originals.entries) {
        expect(loaded[entry.key].rawText, entry.value);
      }
    },
  );

  test(
    'new controller files save beside the selected nested DLL without duplicating settings directories',
    () async {
      final nested = await Directory(
        p.join(game.path, 'Game_Data', 'Plugins'),
      ).create(recursive: true);
      const unrelatedRoot = '[main::general]\nsteam_deck=0\n';
      final rootFile = await writeSettings('configs.main.ini', unrelatedRoot);
      final loaded = await service.load(nested.path);
      const controls = 'Accelerate=trigger_right\nBrake=trigger_left\n';
      final staged = service.stageGeneratedInfo(
        loaded,
        files: {'controller/VehicleControls.txt': controls},
      );
      final target = settingsFile(
        'controller/VehicleControls.txt',
        location: nested.path,
      );
      expect(staged.changedPaths, {'controller/VehicleControls.txt'});
      expect(
        staged.settings['controller/VehicleControls.txt'].category,
        GoldbergSettingsCategory.controller,
      );
      expect(await target.exists(), isFalse);
      expect(
        await Directory(p.join(nested.path, 'steam_settings')).exists(),
        isFalse,
      );

      final saved = await service.save(staged.settings);
      expect(await target.readAsString(encoding: utf8), controls);
      expect(saved['controller/VehicleControls.txt'].isDirty, isFalse);
      expect(saved.pendingAssets, isEmpty);
      expect(await rootFile.readAsString(encoding: utf8), unrelatedRoot);
      expect(
        await Directory(
          p.join(nested.path, 'steam_settings', 'steam_settings'),
        ).exists(),
        isFalse,
      );
      expect(
        await settingsFile('controller/VehicleControls.txt').exists(),
        isFalse,
      );
    },
  );

  test(
    'only image paths referenced by merged achievement icons are staged and saved',
    () async {
      final original = jsonEncode([
        {
          'name': 'FIRST',
          'displayName': 'Local title',
          'description':
              'Text mentioning achievement_images/mentioned-only.png',
          'icon': 'achievement_images/custom.png',
          'icongray': '',
        },
      ]);
      await writeSettings('achievements.json', original);
      final loaded = await service.load(game.path);
      final staged = service.stageGeneratedInfo(
        loaded,
        files: {
          'achievements.json': jsonEncode([
            {'name': 'FIRST', 'icon': 'achievement_images/discarded.png'},
            {
              'name': 'SECOND',
              'icon': 'achievement_images/second.png',
              'icongray': 'achievement_images/second-gray.png',
            },
          ]),
        },
        assets: {
          'achievement_images/discarded.png': [1],
          'achievement_images/second.png': [2],
          'achievement_images/second-gray.png': [3],
          'achievement_images/mentioned-only.png': [4],
          'achievement_images/orphan.png': [5],
        },
      );

      expect(staged.settings.pendingAssets, {
        'achievement_images/second.png': [2],
        'achievement_images/second-gray.png': [3],
      });
      expect(staged.changedPaths, {
        'achievements.json',
        'achievement_images/second.png',
        'achievement_images/second-gray.png',
      });
      expect(
        await Directory(
          p.join(game.path, 'steam_settings', 'achievement_images'),
        ).exists(),
        isFalse,
      );
      expect(
        await settingsFile('achievements.json').readAsString(encoding: utf8),
        original,
      );

      await service.save(staged.settings);
      expect(
        await settingsFile('achievement_images/second.png').readAsBytes(),
        [2],
      );
      expect(
        await settingsFile('achievement_images/second-gray.png').readAsBytes(),
        [3],
      );
      for (final name in ['discarded', 'mentioned-only', 'orphan']) {
        expect(
          await settingsFile('achievement_images/$name.png').exists(),
          isFalse,
        );
      }
    },
  );

  test(
    'saved generated definitions and edits share first bak restore while saves survive',
    () async {
      const originalIni =
          '# Original notes\n[app::dlcs]\nunlock_all=0\n100=Owned DLC\n';
      final originalAchievements = jsonEncode([
        {
          'name': 'FIRST',
          'displayName': 'Original title',
          'icon': 'achievement_images/original.png',
        },
      ]);
      final ini = await writeSettings('configs.app.ini', originalIni);
      final achievements = await writeSettings(
        'achievements.json',
        originalAchievements,
      );
      final save = settingsFile('saves/profile.dat');
      await save.parent.create(recursive: true);
      const saveBytes = [0, 255, 15, 42];
      await save.writeAsBytes(saveBytes);
      final originalIcon = settingsFile('achievement_images/original.png');
      await originalIcon.parent.create(recursive: true);
      const originalIconBytes = [8, 9, 10];
      await originalIcon.writeAsBytes(originalIconBytes);
      final loaded = await service.load(game.path);
      final staged = service.stageGeneratedInfo(
        loaded,
        files: {
          'configs.app.ini': '[app::dlcs]\n100=Remote DLC\n200=New DLC\n',
          'achievements.json': jsonEncode([
            {
              'name': 'SECOND',
              'displayName': 'Generated title',
              'icon': 'achievement_images/generated.png',
            },
          ]),
          'controller/NewControls.txt': 'Jump=button_a\n',
        },
        assets: {
          'achievement_images/generated.png': [5, 6, 7],
        },
      );
      final beforeSave = await diskContents();
      final edited = staged.settings.withDocument(
        staged.settings['configs.app.ini'].withRawText(
          staged.settings['configs.app.ini'].rawText.replaceFirst(
            'Owned DLC',
            'Edited DLC name',
          ),
        ),
      );
      expect(await diskContents(), beforeSave);
      expect(
        await settingsFile('achievement_images/generated.png').exists(),
        isFalse,
      );

      final firstSave = await service.save(edited);
      expect(
        await File('${ini.path}.bak').readAsString(encoding: utf8),
        originalIni,
      );
      expect(
        await File('${achievements.path}.bak').readAsString(encoding: utf8),
        originalAchievements,
      );
      expect(
        await ini.readAsString(encoding: utf8),
        contains('Edited DLC name'),
      );
      expect(
        await settingsFile('achievement_images/generated.png').readAsBytes(),
        [5, 6, 7],
      );
      expect(await settingsFile('controller/NewControls.txt').exists(), isTrue);
      expect(firstSave.pendingAssets, isEmpty);

      final secondDraft = firstSave.withDocument(
        firstSave['configs.app.ini'].withRawText(
          firstSave['configs.app.ini'].rawText.replaceFirst(
            'Edited DLC name',
            'Second saved name',
          ),
        ),
      );
      await service.save(secondDraft);
      expect(
        await File('${ini.path}.bak').readAsString(encoding: utf8),
        originalIni,
      );
      final backup = OfflinePatchBackupStore(game.path);
      expect(await backup.hasBackup(), isTrue);
      await backup.restore();

      expect(await ini.readAsString(encoding: utf8), originalIni);
      expect(
        await achievements.readAsString(encoding: utf8),
        originalAchievements,
      );
      expect(await originalIcon.readAsBytes(), originalIconBytes);
      expect(await save.readAsBytes(), saveBytes);
      expect(
        await settingsFile('achievement_images/generated.png').exists(),
        isFalse,
      );
      expect(
        await settingsFile('controller/NewControls.txt').exists(),
        isFalse,
      );
      expect(await File('${ini.path}.bak').exists(), isFalse);
      expect(await File('${achievements.path}.bak').exists(), isFalse);
      expect(await File(backup.manifestPath).exists(), isFalse);
    },
  );

  test(
    'regular generation skips disabled categories and rejects locked fields before writes',
    () async {
      const originalMain = '[main::general]\nsteam_deck=0\n';
      const originalOverlay =
          '[overlay::general]\nenable_experimental_overlay=0\n';
      await writeSettings('configs.main.ini', originalMain);
      await writeSettings('configs.overlay.ini', originalOverlay);
      final loaded = await service.load(game.path);
      final before = await diskContents();
      const capabilities = GoldbergCapabilities.fromBuild(
        OfflinePatchBuild.regular,
      );
      final skipped = service.stageGeneratedInfo(
        loaded,
        files: {
          'configs.overlay.ini':
              '[overlay::general]\nenable_experimental_overlay=1\n',
          'custom_broadcasts.txt': '192.168.1.255\n',
        },
        capabilities: capabilities,
      );
      expect(skipped.changedPaths, isEmpty);
      expect(skipped.settings['configs.overlay.ini'].rawText, originalOverlay);
      expect(skipped.settings['custom_broadcasts.txt'].rawText, isEmpty);
      final safeDraft = service.stageGeneratedInfo(
        skipped.settings,
        files: {'configs.app.ini': '[app::dlcs]\n200=New DLC\n'},
        capabilities: capabilities,
      );
      expect(safeDraft.changedPaths, {'configs.app.ini'});
      const restrictedMain =
          '[main::general]\nsteam_deck=0\n'
          '[main::connectivity]\nlisten_port=47585\n';
      expect(
        () => service.stageGeneratedInfo(
          safeDraft.settings,
          files: {'configs.main.ini': restrictedMain},
          capabilities: capabilities,
        ),
        throwsA(isA<GoldbergUnsupportedFeatureException>()),
      );
      await expectLater(
        service.save(
          safeDraft.settings.withDocument(
            safeDraft.settings['configs.main.ini'].withRawText(restrictedMain),
          ),
          dirtyPaths: {'configs.app.ini', 'configs.main.ini'},
          capabilities: capabilities,
        ),
        throwsA(isA<GoldbergUnsupportedFeatureException>()),
      );
      expect(await diskContents(), before);
      expect(
        await File(OfflinePatchBackupStore(game.path).manifestPath).exists(),
        isFalse,
      );
      expect(await settingsFile('configs.app.ini').exists(), isFalse);
      expect(await settingsFile('custom_broadcasts.txt').exists(), isFalse);
    },
  );
}
