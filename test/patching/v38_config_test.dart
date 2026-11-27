import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/patching/patching_service.dart';
import 'package:fl_steam_lua/features/patching/v38_config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

Uint8List bytes(String text) => Uint8List.fromList(utf8.encode(text));

void main() {
  const identity = V38SteamIdentity(
    name: 'Current player',
    steamId: '76561198000000123',
  );
  const userText =
      '[user::general]\naccount_name=Player\n'
      'account_steamid=76561197960287930\nlanguage=schinese\n';
  const appText = '[app::dlcs]\nunlock_all=0\n';
  final userPath = p.join('bin', 'steam_settings', 'configs.user.ini');
  final appPath = p.join('bin', 'steam_settings', 'configs.app.ini');
  late Directory temp;
  late Directory game;
  late PatchingService patching;
  late PatchTarget target;
  late AppPaths paths;
  late SettingsStore settings;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('v38-config-');
    game = await Directory(p.join(temp.path, 'game')).create();
    paths = AppPaths(p.join(temp.path, 'app'));
    settings = SettingsStore(paths);
    patching = PatchingService(paths: paths, settings: settings);
    target = PatchTarget(appId: 123, directory: game.path, gameVersion: '100');
  });
  tearDown(() async {
    settings.dispose();
    await temp.delete(recursive: true);
  });

  Future<PatchInstallPlan> prepare({String kind = 'v38'}) =>
      patching.prepareFiles(
        target,
        {
          userPath: bytes(userText),
          appPath: bytes(appText),
          'api.dll': bytes('patch'),
        },
        downloadId: 'fixture',
        kind: kind,
      );

  Future<String> read(String path) =>
      File(p.join(game.path, path)).readAsString();

  test(
    'INI edits preserve BOM, CRLF, comments, spacing, and unknown fields',
    () {
      const source =
          '\uFEFF; Header\r\n[user::general]\r\n'
          ' account_name = Old  \r\naccount_steamid=76561197960287930\r\n'
          '# Keep this\r\nlanguage=schinese\r\n[custom]\r\nvalue=42';
      final written = writeV38Identity(source, identity);
      expect(
        written,
        source
            .replaceFirst('Old', 'Current player')
            .replaceFirst('76561197960287930', identity.steamId),
      );
      expect(readV38Entries(written).map((e) => e.key), [
        'account_name',
        'account_steamid',
        'language',
        'value',
      ]);
      expect(updateV38Entries(source, const []), source);
    },
  );

  test(
    'missing account keys are inserted and duplicate keys are all updated',
    () {
      const source =
          '[user::general]\naccount_name=first\n'
          'account_name=second\n[custom]\nfoo=bar\n';
      final updated = writeV38Identity(source, identity);
      expect('account_name=Current player'.allMatches(updated), hasLength(2));
      expect(
        updated,
        contains('account_steamid=${identity.steamId}\n[custom]'),
      );
      expect(
        writeV38Identity('; Comment', identity),
        '; Comment\n[user::general]\naccount_name=Current player\n'
        'account_steamid=${identity.steamId}\n',
      );
      expect(
        () => writeV38Identity(
          source,
          const V38SteamIdentity(
            name: 'injection\nkey=value',
            steamId: '76561198000000123',
          ),
        ),
        throwsFormatException,
      );
    },
  );

  test('default installation leaves original user details untouched', () async {
    final plan = await prepare();
    expect(plan.canWriteV38Identity, isTrue);
    await patching.executeInstall(plan);
    expect(await read(userPath), userText);
    expect((await prepare(kind: 'local')).canWriteV38Identity, isFalse);
  });

  test(
    'archive identity injection stays transactional and restores originals',
    () async {
      await File(p.join(game.path, userPath)).parent.create(recursive: true);
      await File(p.join(game.path, userPath)).writeAsString('original user');
      final archive = Archive()
        ..addFile(ArchiveFile.string(userPath.replaceAll('\\', '/'), userText))
        ..addFile(ArchiveFile.string(appPath.replaceAll('\\', '/'), appText))
        ..addFile(
          ArchiveFile.string('other/configs.user.ini', '\uFEFF$userText'),
        );
      final zip = await File(
        p.join(temp.path, 'v38.zip'),
      ).writeAsBytes(ZipEncoder().encode(archive));
      final digest = (await sha256.bind(zip.openRead()).first).toString();
      final plan = await patching.prepareArchive(
        target,
        zip.path,
        downloadId: 'archive',
        archiveSha256: digest,
        kind: 'v38',
      );
      final result = await patching.executeInstall(plan, v38Identity: identity);
      expect(await read(userPath), writeV38Identity(userText, identity));
      expect(await read(appPath), appText);
      expect(
        await File(p.join(game.path, 'other/configs.user.ini')).readAsBytes(),
        bytes(writeV38Identity('\uFEFF$userText', identity)),
      );
      expect(result.installation.archiveSha256, digest);
      final uninstall = await patching.prepareUninstall(
        target,
        result.installation.id,
      );
      expect(uninstall.preservedFiles, isEmpty);
      await patching.executeUninstall(uninstall);
      expect(await read(userPath), 'original user');
      expect(await File(p.join(game.path, appPath)).exists(), isFalse);
    },
  );

  test(
    'configuration updates snapshots while uninstall preserves prepatch files',
    () async {
      await File(p.join(game.path, appPath)).parent.create(recursive: true);
      await File(p.join(game.path, appPath)).writeAsString('original app');
      final installed = await patching.executeInstall(await prepare());
      final snapshot = await patching.loadV38Configuration(
        target,
        installed.installation.id,
      );
      expect(snapshot.files.keys, unorderedEquals([userPath, appPath]));
      final saved = writeV38Identity(snapshot.files[userPath]!, identity);
      await patching.saveV38Configuration(snapshot, {
        userPath: saved,
        appPath: appText.replaceFirst('=0', '=1'),
      });
      expect(await read(userPath), saved);
      expect(await read(appPath), contains('unlock_all=1'));
      final overlay = await patching.executeInstall(
        await patching.prepareFiles(
          target,
          {userPath: bytes('overlay')},
          downloadId: 'other',
          kind: 'other',
        ),
      );
      await patching.executeUninstall(
        await patching.prepareUninstall(target, overlay.installation.id),
      );
      expect(await read(userPath), saved);
      final uninstall = await patching.prepareUninstall(
        target,
        installed.installation.id,
      );
      expect(uninstall.preservedFiles, isEmpty);
      await patching.executeUninstall(uninstall);
      expect(await File(p.join(game.path, userPath)).exists(), isFalse);
      expect(await read(appPath), 'original app');
    },
  );

  test(
    'configuration refuses changed files, manifests, and untracked paths',
    () async {
      final installed = await patching.executeInstall(await prepare());
      final snapshot = await patching.loadV38Configuration(
        target,
        installed.installation.id,
      );
      await expectLater(
        patching.saveV38Configuration(snapshot, {'../outside': 'bad'}),
        throwsFormatException,
      );
      await File(p.join(game.path, userPath)).writeAsString('external edit');
      await expectLater(
        patching.saveV38Configuration(snapshot, {appPath: '[app]\nx=1'}),
        throwsA(isA<PatchPlanChangedException>()),
      );
      expect(await read(userPath), 'external edit');
      final refreshed = await patching.loadV38Configuration(
        target,
        installed.installation.id,
      );
      await patching.executeInstall(
        await patching.prepareFiles(
          target,
          {'new.dll': bytes('other')},
          downloadId: 'other',
          kind: 'other',
        ),
      );
      await expectLater(
        patching.saveV38Configuration(refreshed, {appPath: '[app]\nx=1'}),
        throwsA(isA<PatchPlanChangedException>()),
      );
    },
  );

  test(
    'configuration cannot edit a file owned by an overlapping patch',
    () async {
      final installed = await patching.executeInstall(await prepare());
      await patching.executeInstall(
        await patching.prepareFiles(
          target,
          {userPath: bytes('other')},
          downloadId: 'overlay',
          kind: 'other',
        ),
      );
      await expectLater(
        patching.loadV38Configuration(target, installed.installation.id),
        throwsStateError,
      );
      expect(await read(userPath), 'other');
    },
  );

  test(
    'failed configuration writes roll back both files and the manifest',
    () async {
      final installed = await patching.executeInstall(await prepare());
      final snapshot = await patching.loadV38Configuration(
        target,
        installed.installation.id,
      );
      final manifest = File(p.join(game.path, managedPatchManifestFileName));
      final before = await manifest.readAsBytes();
      var count = 0;
      final failing = PatchingService(
        paths: paths,
        settings: settings,
        fileWriter: (file, data) async {
          if (++count == 2) throw const FileSystemException('injected');
          await file.writeAsBytes(data);
        },
      );
      await expectLater(
        failing.saveV38Configuration(snapshot, {
          userPath: 'user changed',
          appPath: 'app changed',
        }),
        throwsA(isA<FileSystemException>()),
      );
      expect(await read(userPath), userText);
      expect(await read(appPath), appText);
      expect(await manifest.readAsBytes(), before);
    },
  );

  test(
    'identity can be applied to a no-op plan without losing uninstall tracking',
    () async {
      final installed = await patching.executeInstall(await prepare());
      final plan = await prepare();
      expect(plan.isNoOp, isTrue);
      expect(plan.canWriteV38Identity, isTrue);
      final updated = await patching.executeInstall(
        plan,
        v38Identity: identity,
      );
      expect(updated.isNoOp, isFalse);
      expect(await read(userPath), writeV38Identity(userText, identity));
      expect(updated.installation.id, installed.installation.id);
      final uninstall = await patching.prepareUninstall(
        target,
        installed.installation.id,
      );
      expect(uninstall.preservedFiles, isEmpty);
      await patching.executeUninstall(uninstall);
      expect(await File(p.join(game.path, userPath)).exists(), isFalse);
    },
  );
}
