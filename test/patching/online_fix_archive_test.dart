import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/patching/patching_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temporary;
  late Directory game;
  late PatchingService patching;
  late PatchTarget target;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('online-fix-archive-');
    game = await Directory(p.join(temporary.path, 'game')).create();
    final paths = AppPaths(p.join(temporary.path, 'app'));
    patching = PatchingService(paths: paths, settings: SettingsStore(paths));
    target = PatchTarget(appId: 123, directory: game.path, gameVersion: '100');
  });
  tearDown(() => temporary.delete(recursive: true));

  Future<void> existing(String relative, String text) async {
    final file = File(p.join(game.path, relative));
    await file.parent.create(recursive: true);
    await file.writeAsString(text);
  }

  Future<PatchInstallPlan> prepare(Map<String, String> contents) async {
    final archive = Archive();
    for (final entry in contents.entries) {
      archive.addFile(ArchiveFile.string(entry.key, entry.value));
    }
    final file = File(p.join(temporary.path, 'fix.zip'));
    await file.writeAsBytes(ZipEncoder().encode(archive));
    return patching.prepareArchive(
      target,
      file.path,
      downloadId: 'online-fix',
      archiveSha256: (await sha256.bind(file.openRead()).first).toString(),
      kind: 'fix',
      matchGameFiles: true,
    );
  }

  test(
    'flat online fix maps the whole package to the unique game folder',
    () async {
      await existing('Binaries/Win64/steam_api64.dll', 'original');
      await existing('Binaries/Win64/game.exe', 'game');
      var plan = await prepare({
        'steam_api64.dll': 'patched',
        'OnlineFix.ini': 'config',
        'game.exe': 'loader',
      });
      expect(plan.destinationRoot, p.join('Binaries', 'Win64'));
      expect(
        plan.preview.replacedFiles,
        contains(p.join('Binaries', 'Win64', 'steam_api64.dll')),
      );
      plan = await patching.selectExecutables(plan, {
        p.join('Binaries', 'Win64', 'game.exe'),
      });
      expect(plan.destinationRoot, p.join('Binaries', 'Win64'));
      final result = await patching.executeInstall(plan);
      expect(
        await File(
          p.join(game.path, 'Binaries', 'Win64', 'steam_api64.dll'),
        ).readAsString(),
        'patched',
      );
      expect(
        await File(
          p.join(game.path, 'Binaries', 'Win64', 'game.exe'),
        ).readAsString(),
        'game',
      );
      expect(await File(p.join(game.path, 'OnlineFix.ini')).exists(), isFalse);
      await File(p.join(temporary.path, 'fix.zip')).delete();
      await patching.executeUninstall(
        await patching.prepareUninstall(target, result.installation.id),
      );
      expect(
        await File(
          p.join(game.path, 'Binaries', 'Win64', 'steam_api64.dll'),
        ).readAsString(),
        'original',
      );
      expect(
        await File(
          p.join(game.path, 'Binaries', 'Win64', 'OnlineFix.ini'),
        ).exists(),
        isFalse,
      );
    },
  );

  test(
    'matched wrapper is removed while actual game subdirectories stay',
    () async {
      await existing('Binaries/Win64/steam_api64.dll', 'original');
      final plan = await prepare({
        'Fix/Binaries/Win64/steam_api64.dll': 'patched',
        'Fix/Binaries/Win64/OnlineFix.ini': 'config',
      });
      expect(plan.archiveRoot, 'Fix');
      expect(plan.destinationRoot, isNull);
      expect(plan.preview.replacedFiles, [
        p.join('Binaries', 'Win64', 'steam_api64.dll'),
      ]);
      expect(plan.preview.addedFiles, [
        p.join('Binaries', 'Win64', 'OnlineFix.ini'),
      ]);
    },
  );

  test(
    'existing relative paths keep bin directory and package root files',
    () async {
      await existing('bin/steam_api64.dll', 'original');
      final plan = await prepare({
        'bin/steam_api64.dll': 'patched',
        'OnlineFix.ini': 'config',
      });
      expect(plan.archiveRoot, isNull);
      expect(plan.destinationRoot, isNull);
      expect(plan.preview.replacedFiles, [p.join('bin', 'steam_api64.dll')]);
      expect(plan.preview.addedFiles, ['OnlineFix.ini']);
    },
  );

  test(
    'ambiguous and unmatched destinations do not write game files',
    () async {
      await existing('first/steam_api64.dll', 'first');
      await existing('second/steam_api64.dll', 'second');
      await expectLater(
        prepare({'steam_api64.dll': 'patched'}),
        throwsA(isA<PatchPlacementException>()),
      );
      await expectLater(
        prepare({'unrelated.dll': 'patched'}),
        throwsA(isA<PatchPlacementException>()),
      );
      expect(
        await File(
          p.join(game.path, 'first', 'steam_api64.dll'),
        ).readAsString(),
        'first',
      );
      expect(
        await File(p.join(game.path, managedPatchManifestFileName)).exists(),
        isFalse,
      );
    },
  );

  test(
    'external decoder rejects unsafe paths and duplicates before extraction',
    () async {
      for (final names in [
        ['../escape.dll'],
        ['same.dll', 'SAME.dll'],
      ]) {
        final content = Archive();
        for (final name in names) {
          content.addFile(ArchiveFile.string(name, 'fixture'));
        }
        // 7-Zip detects the format from bytes, independently of the extension.
        final archive = File(p.join(temporary.path, 'renamed.rar'));
        await archive.writeAsBytes(ZipEncoder().encode(content));
        await expectLater(
          readArchiveFiles(archive.path),
          throwsA(isA<FormatException>()),
        );
        expect(
          await File(p.join(temporary.path, 'escape.dll')).exists(),
          isFalse,
        );
      }
    },
    skip: !Platform.isWindows,
  );

  test(
    'bundled decoder reads encrypted 7z and rejects the wrong password',
    () async {
      final archive = File(p.join(temporary.path, 'encrypted.7z'));
      await archive.writeAsBytes(
        base64Decode(
          'N3q8ryccAAQJdDoZsAAAAAAAAAAwAAAAAAAAAHCTjiP6xMW+ykoxYH2sZfqIX3Wi9O52iBVFGbgy4t9kDFsnwi/O+9jebbimmNqlJog4BFiTBaqFltJaBX2cN2MLxhOg/ukwEDaJK1VL+6W+0H3HPZHapAk0Xtj2FyjGj9ChOOlvOGOhFElRFPxmFE6k2v6SoyH7HNsJ49V7ZpAt0I5atOHme0v9F6rApGYXVrO64D7ZFwdIGHaYgrvnxBkiBtCPxAppA0GcxjWvbvyUoJHp9RcGIAEJgJAABwsBAAEkBvEHARJTD74lg7CLx3h2m0xoS8HGIk4MgIoKAeB3yUAAAA==',
        ),
      );
      expect(
        supportsPatchArchive(archive.path, password: 'online-fix.me'),
        isTrue,
      );
      final files = await readArchiveFiles(
        archive.path,
        password: 'online-fix.me',
      );
      expect(utf8.decode(files['steam_api64.dll']!), 'archive-fixture');
      await expectLater(
        readArchiveFiles(archive.path, password: 'wrong'),
        throwsA(isA<FormatException>()),
      );
    },
    skip: !Platform.isWindows,
  );
}
