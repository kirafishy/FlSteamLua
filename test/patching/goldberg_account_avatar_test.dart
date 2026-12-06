import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_steam_lua/features/patching/goldberg_account_avatar.dart';
import 'package:fl_steam_lua/features/patching/goldberg_game_settings.dart';
import 'package:fl_steam_lua/features/patching/offline_patch_backup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jVmoAAAAASUVORK5CYII=',
);
const _jpeg = [0xff, 0xd8, 0xff, 0xe0, 0, 16, 74, 70, 73, 70, 0, 0xff, 0xd9];

void main() {
  late Directory fixture;
  late Directory game;
  late Directory location;
  late Directory templates;
  late GoldbergGameSettingsService service;

  File settingsFile(String name, {Directory? parent}) =>
      File(p.join((parent ?? location).path, 'steam_settings', name));

  Future<File> writeAsset(String name, List<int> bytes) async {
    final file = settingsFile(name);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes);
    return file;
  }

  Future<Map<String, String>> snapshot() async => {
    await for (final file in fixture.list(recursive: true, followLinks: false))
      if (file is File)
        p.relative(file.path, from: fixture.path): base64Encode(
          await file.readAsBytes(),
        ),
  };

  setUp(() async {
    final parent = Directory(
      p.join(Directory.current.path, '.temp', 'goldberg-avatar-tests'),
    );
    await parent.create(recursive: true);
    fixture = (await parent.createTemp('case-')).absolute;
    game = await Directory(p.join(fixture.path, 'game')).create();
    location = await Directory(p.join(game.path, 'bin')).create();
    templates = await Directory(p.join(fixture.path, 'templates')).create();
    service = GoldbergGameSettingsService(
      packageTemplateDirectory: templates.path,
      backupDirectory: game.path,
    );
  });

  tearDown(() async => fixture.delete(recursive: true));

  test(
    'account file bytes determine a supported name without trusting extension',
    () async {
      final source = File(p.join(fixture.path, 'steam-user.jpeg'));
      await source.writeAsBytes(_png);
      final avatar = await GoldbergAccountAvatar.fromFile(source.path);
      expect(avatar.filename, 'account_avatar.png');
      expect(avatar.bytes, _png);
      expect(
        GoldbergAccountAvatar.fromBytes(_jpeg).filename,
        'account_avatar.jpg',
      );
      expect(() => avatar.bytes[0] = 0, throwsUnsupportedError);
      expect(await source.readAsBytes(), _png);
    },
  );

  test(
    'avatar boundary rejects unsupported content and excessive file sizes',
    () async {
      for (final bytes in [
        <int>[],
        utf8.encode('<html>not a picture</html>'),
        utf8.encode('GIF89a'),
      ]) {
        expect(
          () => GoldbergAccountAvatar.fromBytes(bytes),
          throwsA(
            isA<GoldbergAccountAvatarException>().having(
              (error) => error.code,
              'code',
              'invalidImage',
            ),
          ),
        );
      }
      final file = File(p.join(fixture.path, 'oversized.png'));
      final oversized = Uint8List(GoldbergAccountAvatar.maximumBytes + 1);
      await file.writeAsBytes(oversized);
      await expectLater(
        GoldbergAccountAvatar.fromFile(file.path),
        throwsA(
          isA<GoldbergAccountAvatarException>().having(
            (error) => error.code,
            'code',
            'imageTooLarge',
          ),
        ),
      );
      await expectLater(
        GoldbergAccountAvatar.fromFile(p.join(fixture.path, 'missing.png')),
        throwsA(isA<FileSystemException>()),
      );
    },
  );

  test(
    'avatar choice stages only image bytes and preserves identity and unsaved fields',
    () async {
      final loaded = await service.load(location.path);
      final identity = loaded.withDocument(
        loaded['configs.user.ini'].withRawText(
          '# Keep identity\n[user::general]\naccount_name=Player\n'
          'account_steamid=76561198000000001\n',
        ),
      );
      final draft = identity.withDocument(
        identity['configs.main.ini'].withRawText(
          '[main::general]\nenable_account_avatar=0\nsteam_deck=1\n',
        ),
      );
      final original = await snapshot();
      final staged = service.stageAccountAvatar(
        draft,
        GoldbergAccountAvatar.fromBytes(_png),
      );
      expect(staged.pendingAssets, {'account_avatar.png': _png});
      expect(staged.pendingAssetDeletions, {
        'account_avatar.jpg',
        'account_avatar.jpeg',
      });
      expect(
        staged['configs.user.ini'].rawText,
        draft['configs.user.ini'].rawText,
      );
      expect(
        staged['configs.main.ini'].rawText,
        draft['configs.main.ini'].rawText,
      );
      expect(draft.pendingAssets, isEmpty);
      expect(await snapshot(), original);
    },
  );

  test(
    'repeated choices retain one avatar and survive other draft edits and generation',
    () async {
      var draft = service
          .stageGeneratedInfo(
            await service.load(location.path),
            files: {
              'achievements.json': jsonEncode([
                {'name': 'ACH', 'icon': 'achievement_images/fixture.png'},
              ]),
            },
            assets: {'achievement_images/fixture.png': _png},
          )
          .settings;
      draft = service.stageAccountAvatar(
        draft,
        GoldbergAccountAvatar.fromBytes(_png),
      );
      draft = service.stageAccountAvatar(
        draft,
        GoldbergAccountAvatar.fromBytes(_jpeg),
      );
      draft = draft.withDocument(
        draft['configs.app.ini'].withRawText('[app::dlcs]\n100=Local\n'),
      );
      draft = service
          .stageGeneratedInfo(
            draft,
            files: {'supported_languages.txt': 'english\n'},
          )
          .settings;
      expect(draft.pendingAssets, {
        'achievement_images/fixture.png': _png,
        'account_avatar.jpg': _jpeg,
      });
      expect(draft.pendingAssetDeletions, {
        'account_avatar.png',
        'account_avatar.jpeg',
      });
      expect(draft['configs.app.ini'].rawText, '[app::dlcs]\n100=Local\n');
      expect(draft['supported_languages.txt'].rawText, 'english\n');
      expect(await settingsFile('account_avatar.jpg').exists(), isFalse);
    },
  );

  test(
    'saving at selected location keeps first bak and restores removed alternate images',
    () async {
      const originalJpg = [10, 11, 12];
      const originalPng = [20, 21, 22];
      final jpg = await writeAsset('account_avatar.jpg', originalJpg);
      final png = await writeAsset('account_avatar.png', originalPng);
      final defaultAvatar = await writeAsset('account_avatar_default.png', [
        30,
        31,
      ]);
      final unrelatedSave = await writeAsset('save.dat', [40, 41]);
      final rootAvatar = settingsFile('account_avatar.png', parent: game);
      await rootAvatar.parent.create();
      await rootAvatar.writeAsBytes([50, 51]);
      final source = File(p.join(fixture.path, 'cache-image.jpeg'));
      await source.writeAsBytes(_jpeg);
      final staged = service.stageAccountAvatar(
        await service.load(location.path),
        await GoldbergAccountAvatar.fromFile(source.path),
      );
      expect(await png.readAsBytes(), originalPng);
      var saved = await service.save(staged);
      expect(await jpg.readAsBytes(), _jpeg);
      expect(await File('${jpg.path}.bak').readAsBytes(), originalJpg);
      expect(await png.exists(), isFalse);
      expect(await File('${png.path}.bak').readAsBytes(), originalPng);
      expect(saved.pendingAssets, isEmpty);
      expect(saved.pendingAssetDeletions, isEmpty);
      saved = await service.save(
        service.stageAccountAvatar(
          saved,
          GoldbergAccountAvatar.fromBytes(_png),
        ),
      );
      expect(await png.readAsBytes(), _png);
      expect(await jpg.exists(), isFalse);
      expect(await File('${png.path}.bak').readAsBytes(), originalPng);
      expect(await File('${jpg.path}.bak').readAsBytes(), originalJpg);
      await OfflinePatchBackupStore(game.path).restore();
      expect(await jpg.readAsBytes(), originalJpg);
      expect(await png.readAsBytes(), originalPng);
      expect(await defaultAvatar.readAsBytes(), [30, 31]);
      expect(await unrelatedSave.readAsBytes(), [40, 41]);
      expect(await rootAvatar.readAsBytes(), [50, 51]);
      expect(await source.readAsBytes(), _jpeg);
      expect(await File('${jpg.path}.bak').exists(), isFalse);
      expect(await File('${png.path}.bak').exists(), isFalse);
    },
  );

  test(
    'restoration removes an avatar added to an otherwise empty selected directory',
    () async {
      final staged = service.stageAccountAvatar(
        await service.load(location.path),
        GoldbergAccountAvatar.fromBytes(_png),
      );
      await service.save(staged);
      final avatar = settingsFile('account_avatar.png');
      expect(await avatar.readAsBytes(), _png);
      expect(await File('${avatar.path}.bak').exists(), isFalse);
      await OfflinePatchBackupStore(game.path).restore();
      expect(await avatar.exists(), isFalse);
      expect(
        await Directory(p.join(location.path, 'steam_settings')).exists(),
        isFalse,
      );
    },
  );
}
