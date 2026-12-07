import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/patching/cw_authorization.dart';
import 'package:fl_steam_lua/features/patching/patching_service.dart';
import 'package:fl_steam_lua/features/patching/ticket_authorization.dart';
import 'package:fl_steam_lua/features/patching/ticket_authorization_record.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import '../support/recording_library.dart';
import 'package:crypto/crypto.dart';

Uint8List bytes(String value) => Uint8List.fromList(utf8.encode(value));

void main() {
  late Directory temporary;
  late Directory game;
  late AppPaths paths;
  late SettingsStore settings;
  late PatchingService patching;
  late RecordingLibrary library;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('flsteam-patch-test-');
    game = await Directory(p.join(temporary.path, 'game')).create();
    paths = AppPaths(p.join(temporary.path, 'app'));
    settings = SettingsStore(paths);
    library = RecordingLibrary(paths: paths, settings: settings);
    patching = PatchingService(paths: paths, settings: settings);
  });
  tearDown(() async => temporary.delete(recursive: true));

  test(
    'partial write failure rolls back previous files and additions',
    () async {
      await File(p.join(game.path, 'api.dll')).writeAsString('original');
      var writes = 0;
      final failing = PatchingService(
        paths: paths,
        settings: settings,
        fileWriter: (file, data) async {
          if (++writes == 3) {
            throw const FileSystemException('injected disk failure');
          }
          await file.parent.create(recursive: true);
          await file.writeAsBytes(data);
        },
      );
      await expectLater(
        failing
            .prepareFiles(
              PatchTarget(appId: 123, directory: game.path, gameVersion: '100'),
              {
                'api.dll': bytes('patched'),
                'new.ini': bytes('new'),
                'last.dll': bytes('last'),
              },
              downloadId: 'generated',
              kind: 'test',
            )
            .then(failing.executeInstall),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        await File(p.join(game.path, 'api.dll')).readAsString(),
        'original',
      );
      expect(await File(p.join(game.path, 'new.ini')).exists(), isFalse);
      expect(await File(p.join(game.path, 'last.dll')).exists(), isFalse);
      expect(await File(p.join(game.path, 'api.dll.bak')).exists(), isFalse);
    },
  );

  test(
    'managed patch installs preserve one original backup and uninstall a patch stack',
    () async {
      await File(p.join(game.path, 'api.dll')).writeAsString('original');
      final first = await _writeArchive(temporary, 'first.zip', {
        'api.dll': 'first-patch',
        'new/first.ini': 'first-new',
      });
      final second = await _writeArchive(temporary, 'second.zip', {
        'api.dll': 'second-patch',
        'new/second.ini': 'second-new',
      });
      final firstDigest = await sha256.bind(first.openRead()).first;
      final secondDigest = await sha256.bind(second.openRead()).first;

      final firstInstall = await patching
          .prepareArchive(
            PatchTarget(appId: 123, directory: game.path, gameVersion: '100'),
            first.path,
            downloadId: 'patch:first',
            archiveSha256: firstDigest.toString(),
            kind: 'vm',
            buildId: '100',
          )
          .then(patching.executeInstall);
      expect(firstInstall.backedUpFiles, 1);
      final originalBackup = File(p.join(game.path, 'api.dll.bak'));
      expect(await originalBackup.readAsString(), 'original');
      expect(
        await File(p.join(game.path, 'api.dll')).readAsString(),
        'first-patch',
      );
      final manifestFile = File(
        p.join(game.path, managedPatchManifestFileName),
      );
      expect(await manifestFile.exists(), isTrue);

      final preview = (await patching.prepareArchive(
        PatchTarget(appId: 123, directory: game.path, gameVersion: '100'),
        second.path,
        downloadId: 'patch:second',
        archiveSha256: secondDigest.toString(),
        kind: 'vm',
      )).preview;
      expect(preview.replacedFiles, contains('api.dll'));
      expect(preview.addedFiles, contains(p.join('new', 'second.ini')));
      expect(preview.conflictFiles, contains('api.dll'));

      final secondInstall = await patching
          .prepareArchive(
            PatchTarget(appId: 123, directory: game.path, gameVersion: '100'),
            second.path,
            downloadId: 'patch:second',
            archiveSha256: secondDigest.toString(),
            kind: 'vm',
            buildId: '100',
          )
          .then(patching.executeInstall);
      expect(
        await File(p.join(game.path, 'api.dll')).readAsString(),
        'second-patch',
      );
      expect(secondInstall.backedUpFiles, 0);
      expect(await originalBackup.readAsString(), 'original');
      expect(
        (await patching.installedPatches(game.path, appId: 123)).length,
        2,
      );

      await patching
          .prepareUninstall(
            PatchTarget(appId: 123, directory: game.path, gameVersion: '100'),
            secondInstall.installation.id,
          )
          .then(patching.executeUninstall);
      expect(
        await File(p.join(game.path, 'api.dll')).readAsString(),
        'first-patch',
      );
      expect(await originalBackup.readAsString(), 'original');
      expect(
        await File(p.join(game.path, 'new', 'second.ini')).exists(),
        isFalse,
      );

      await patching
          .prepareUninstall(
            PatchTarget(appId: 123, directory: game.path, gameVersion: '100'),
            firstInstall.installation.id,
          )
          .then(patching.executeUninstall);
      expect(
        await File(p.join(game.path, 'api.dll')).readAsString(),
        'original',
      );
      expect(
        await File(p.join(game.path, 'new', 'first.ini')).exists(),
        isFalse,
      );
      expect(await manifestFile.exists(), isFalse);
      expect(await originalBackup.exists(), isFalse);

      final originalBackups = <File>[];
      final backupDirectory = Directory(paths.file('backups/patches'));
      if (await backupDirectory.exists()) {
        await for (final entity in backupDirectory.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is File && entity.path.contains('originals')) {
            originalBackups.add(entity);
          }
        }
      }
      expect(originalBackups, isEmpty);
    },
  );

  test(
    'managed patch write failure restores files and removes a new manifest',
    () async {
      await File(p.join(game.path, 'api.dll')).writeAsString('original');
      final archive = await _writeArchive(temporary, 'failing.zip', {
        'api.dll': 'patched',
        'added.ini': 'new',
      });
      final digest = await sha256.bind(archive.openRead()).first;
      var writes = 0;
      final failing = PatchingService(
        paths: paths,
        settings: settings,
        fileWriter: (file, data) async {
          if (++writes == 2) {
            throw const FileSystemException('injected managed write failure');
          }
          await file.parent.create(recursive: true);
          await file.writeAsBytes(data);
        },
      );
      await expectLater(
        failing
            .prepareArchive(
              PatchTarget(appId: 123, directory: game.path, gameVersion: '100'),
              archive.path,
              downloadId: 'patch:failing',
              archiveSha256: digest.toString(),
              kind: 'vm',
            )
            .then(failing.executeInstall),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        await File(p.join(game.path, 'api.dll')).readAsString(),
        'original',
      );
      expect(await File(p.join(game.path, 'added.ini')).exists(), isFalse);
      expect(
        await File(p.join(game.path, managedPatchManifestFileName)).exists(),
        isFalse,
      );
      expect(await failing.installedPatches(game.path, appId: 123), isEmpty);
      expect(await File(p.join(game.path, 'api.dll.bak')).exists(), isFalse);
    },
  );

  test(
    'changed game build invalidates original backups but removes patch additions',
    () async {
      await File(p.join(game.path, 'api.dll')).writeAsString('original');
      final archive = await _writeArchive(temporary, 'versioned.zip', {
        'api.dll': 'patched',
        'added.ini': 'patch-only',
      });
      final digest = await sha256.bind(archive.openRead()).first;
      final install = await patching
          .prepareArchive(
            PatchTarget(appId: 123, directory: game.path, gameVersion: '100'),
            archive.path,
            downloadId: 'patch:versioned',
            archiveSha256: digest.toString(),
            kind: 'vm',
          )
          .then(patching.executeInstall);
      await File(p.join(game.path, 'api.dll')).writeAsString('steam-updated');

      final result = await patching
          .prepareUninstall(
            PatchTarget(appId: 123, directory: game.path, gameVersion: '200'),
            install.installation.id,
          )
          .then(patching.executeUninstall);
      expect(result.backupInvalidated, isTrue);
      expect(result.staleBackups, 1);
      expect(
        await File(p.join(game.path, 'api.dll')).readAsString(),
        'steam-updated',
      );
      expect(await File(p.join(game.path, 'added.ini')).exists(), isFalse);
      expect(
        await File(p.join(game.path, 'api.dll.bak')).readAsString(),
        'original',
      );
    },
  );

  test(
    'new patch installation waits for stale patches to be removed',
    () async {
      final first = await _writeArchive(temporary, 'first-version.zip', {
        'api.dll': 'first-patch',
      });
      final second = await _writeArchive(temporary, 'next-version.zip', {
        'api.dll': 'next-patch',
      });
      final firstDigest = await sha256.bind(first.openRead()).first;
      final secondDigest = await sha256.bind(second.openRead()).first;
      await patching
          .prepareArchive(
            PatchTarget(appId: 123, directory: game.path, gameVersion: '100'),
            first.path,
            downloadId: 'patch:first-version',
            archiveSha256: firstDigest.toString(),
            kind: 'vm',
          )
          .then(patching.executeInstall);

      await expectLater(
        patching
            .prepareArchive(
              PatchTarget(appId: 123, directory: game.path, gameVersion: '200'),
              second.path,
              downloadId: 'patch:next-version',
              archiveSha256: secondDigest.toString(),
              kind: 'vm',
            )
            .then(patching.executeInstall),
        throwsA(isA<PatchVersionChangedException>()),
      );
      expect(
        await File(p.join(game.path, 'api.dll')).readAsString(),
        'first-patch',
      );
      expect(
        (await patching.installedPatches(game.path, appId: 123)).length,
        1,
      );
    },
  );

  test(
    'archive reader rejects unsafe paths and case duplicates before writes',
    () async {
      for (final name in [
        '../escape.dll',
        '/root.dll',
        r'C:\escape.dll',
        r'..\escape.dll',
      ]) {
        final archive = Archive()..addFile(ArchiveFile(name, 1, [1]));
        final file = File(p.join(temporary.path, 'bad.zip'));
        await file.writeAsBytes(ZipEncoder().encode(archive));
        await expectLater(
          readArchiveFiles(file.path),
          throwsA(isA<FormatException>()),
        );
      }
      final duplicate = Archive()
        ..addFile(ArchiveFile('a.dll', 1, [1]))
        ..addFile(ArchiveFile('A.dll', 1, [2]));
      final file = File(p.join(temporary.path, 'duplicate.zip'));
      await file.writeAsBytes(ZipEncoder().encode(duplicate));
      await expectLater(
        readArchiveFiles(file.path),
        throwsA(isA<FormatException>()),
      );
    },
  );

  List<int> tarFixture() => TarEncoder().encode(
    Archive()
      ..addFile(ArchiveFile.string('first.dll', 'first'))
      ..addFile(ArchiveFile.string('second.dll', 'second')),
  );

  test('TAR and TGZ patch archives retain every file', () async {
    final tar = tarFixture();
    for (final extension in ['tar', 'tar.gz', 'tgz']) {
      final file = File(p.join(temporary.path, 'complete.$extension'));
      await file.writeAsBytes(
        extension == 'tar' ? tar : GZipEncoder().encode(tar),
      );
      final files = await readArchiveFiles(file.path);
      expect(files.keys, unorderedEquals(['first.dll', 'second.dll']));
      expect(utf8.decode(files['first.dll']!), 'first');
      expect(utf8.decode(files['second.dll']!), 'second');
    }
  });

  test(
    'TAR and TGZ reject truncation and corrupt headers before installation',
    () async {
      final complete = tarFixture();
      final corruptHeader = List<int>.of(complete)..[1024] ^= 1;
      final original = File(p.join(game.path, 'first.dll'));
      await original.writeAsString('original');
      for (final damaged in [complete.sublist(0, 1538), corruptHeader]) {
        for (final extension in ['tar', 'tar.gz', 'tgz']) {
          final file = File(p.join(temporary.path, 'damaged.$extension'));
          await file.writeAsBytes(
            extension == 'tar' ? damaged : GZipEncoder().encode(damaged),
          );
          await expectLater(
            readArchiveFiles(file.path),
            throwsA(isA<FormatException>()),
          );
          await expectLater(
            patching
                .prepareArchive(
                  PatchTarget(
                    appId: 123,
                    directory: game.path,
                    gameVersion: '100',
                  ),
                  file.path,
                  downloadId: 'damaged-tar',
                  archiveSha256: sha256
                      .convert(await file.readAsBytes())
                      .toString(),
                  kind: 'test',
                )
                .then(patching.executeInstall),
            throwsA(isA<FormatException>()),
          );
          expect(await original.readAsString(), 'original');
          expect(await File(p.join(game.path, 'second.dll')).exists(), isFalse);
          expect(await patching.installedPatches(game.path), isEmpty);
        }
      }
    },
  );

  test('TGZ rejects a corrupt or truncated gzip trailer', () async {
    final complete = GZipEncoder().encode(tarFixture());
    final corruptChecksum = List<int>.of(complete)..[complete.length - 8] ^= 1;
    for (final damaged in [
      corruptChecksum,
      complete.sublist(0, complete.length - 4),
    ]) {
      final file = File(p.join(temporary.path, 'damaged.tgz'));
      await file.writeAsBytes(damaged);
      await expectLater(
        readArchiveFiles(file.path),
        throwsA(isA<FormatException>()),
      );
    }
  });

  test(
    'large patch archive preparation keeps the UI event loop responsive',
    () async {
      final content = Uint8List(48 * 1024 * 1024);
      await File(
        p.join(game.path, 'large.bin'),
      ).writeAsBytes(Uint8List(content.length));
      final archive = Archive()
        ..addFile(ArchiveFile('large.bin', content.length, content));
      final file = File(p.join(temporary.path, 'large-patch.zip'));
      await file.writeAsBytes(ZipEncoder().encode(archive));
      final digest = await sha256.bind(file.openRead()).first;

      var longestEventLoopGap = Duration.zero;
      final sinceLastTick = Stopwatch()..start();
      final timer = Timer.periodic(const Duration(milliseconds: 2), (_) {
        final gap = sinceLastTick.elapsed;
        if (gap > longestEventLoopGap) longestEventLoopGap = gap;
        sinceLastTick.reset();
      });
      try {
        final plan = await patching.prepareArchive(
          PatchTarget(appId: 123, directory: game.path, gameVersion: '100'),
          file.path,
          downloadId: 'large-patch',
          archiveSha256: digest.toString(),
          kind: 'test',
        );
        expect(plan.preview.totalBytes, content.length);
        await patching.executeInstall(plan);
      } finally {
        timer.cancel();
      }
      expect(longestEventLoopGap, lessThan(const Duration(milliseconds: 300)));
    },
  );

  test(
    'bundled decoder reads 7z packages created by Windows tar',
    () async {
      final original = File(p.join(game.path, 'fixture.dll'));
      await original.writeAsString('fixture bytes');
      final archive = p.join(temporary.path, 'fixture.7z');
      final process = await Process.run('tar', [
        '--format=7zip',
        '-cf',
        archive,
        '-C',
        game.path,
        'fixture.dll',
      ]);
      expect(process.exitCode, 0, reason: '${process.stderr}');
      final files = await readArchiveFiles(archive);
      expect(utf8.decode(files['fixture.dll']!), 'fixture bytes');
    },
    skip: !Platform.isWindows,
  );

  PatchTarget target([String build = '100']) =>
      PatchTarget(appId: 123, directory: game.path, gameVersion: build);
  Future<PatchInstallResult> installFiles(
    Map<String, String> files, {
    String id = 'test',
    PatchingService? service,
  }) async {
    final installer = service ?? patching;
    return installer.executeInstall(
      await installer.prepareFiles(
        target(),
        {for (final e in files.entries) e.key: bytes(e.value)},
        downloadId: id,
        kind: 'test',
      ),
    );
  }

  test(
    'archive preserves nested directories and strips only an explicit root',
    () async {
      final archive = await _writeArchive(temporary, 'layout.zip', {
        'wrapper/Binaries/Win64/steam_api64.dll': 'dll',
      });
      expect((await readArchiveFiles(archive.path)).keys, [
        p.join('wrapper', 'Binaries', 'Win64', 'steam_api64.dll'),
      ]);
      final plan = await patching.prepareArchive(
        PatchTarget(appId: 123, directory: game.path, gameVersion: '100'),
        archive.path,
        downloadId: 'nested',
        archiveSha256: (await sha256.bind(archive.openRead()).first).toString(),
        kind: 'test',
        archiveRoot: 'wrapper',
      );
      expect(plan.preview.addedFiles, [
        p.join('Binaries', 'Win64', 'steam_api64.dll'),
      ]);
      final installed = await patching.executeInstall(plan);
      expect(
        await File(
          p.join(game.path, 'Binaries', 'Win64', 'steam_api64.dll'),
        ).readAsString(),
        'dll',
      );
      expect(
        await File(p.join(game.path, 'steam_api64.dll')).exists(),
        isFalse,
      );
      await patching.executeUninstall(
        await patching.prepareUninstall(target(), installed.installation.id),
      );
      expect(
        await File(
          p.join(game.path, 'Binaries', 'Win64', 'steam_api64.dll'),
        ).exists(),
        isFalse,
      );
    },
  );

  test(
    'password ZIP deploys and uninstalls without the source or password',
    () async {
      final content = Archive()
        ..addFile(ArchiveFile('Binaries/Win64/api.dll', 3, bytes('zip')));
      final source = File(p.join(temporary.path, 'encrypted.zip'));
      await source.writeAsBytes(
        ZipEncoder(password: 'online-fix.me').encode(content),
      );
      await expectLater(
        readArchiveFiles(source.path, password: 'wrong'),
        throwsA(isA<Exception>()),
      );
      final plan = await patching.prepareArchive(
        target(),
        source.path,
        downloadId: 'password',
        archiveSha256: (await sha256.bind(source.openRead()).first).toString(),
        kind: 'online',
        password: 'online-fix.me',
      );
      final installed = await patching.executeInstall(plan);
      await source.delete();
      expect(
        await File(
          p.join(game.path, 'Binaries', 'Win64', 'api.dll'),
        ).readAsString(),
        'zip',
      );
      await patching.executeUninstall(
        await patching.prepareUninstall(target(), installed.installation.id),
      );
      expect(
        await File(p.join(game.path, 'Binaries', 'Win64', 'api.dll')).exists(),
        isFalse,
      );
    },
  );

  test(
    'Windows casing across packages retains a unique original',
    () async {
      final destination = File(p.join(game.path, 'api.dll'));
      await destination.writeAsString('original');
      final first = await installFiles({'api.dll': 'first'}, id: 'first');
      final second = await installFiles({'API.DLL': 'second'}, id: 'second');
      await patching.executeUninstall(
        await patching.prepareUninstall(target(), second.installation.id),
      );
      expect(await destination.readAsString(), 'first');
      await patching.executeUninstall(
        await patching.prepareUninstall(target(), first.installation.id),
      );
      expect(await destination.readAsString(), 'original');
    },
    skip: !Platform.isWindows,
  );

  test('an existing adjacent backup remains the first original', () async {
    final destination = File(p.join(game.path, 'api.dll'));
    final backup = File('${destination.path}.bak');
    await destination.writeAsString('previously-modified');
    await backup.writeAsString('first-original');
    final installed = await installFiles({
      'api.dll': 'new-patch',
      'added/config.ini': 'added',
    });
    expect(installed.backedUpFiles, 0);
    expect(await destination.readAsString(), 'new-patch');
    expect(await backup.readAsString(), 'first-original');
    final manifest =
        jsonDecode(
              await File(
                p.join(game.path, managedPatchManifestFileName),
              ).readAsString(),
            )
            as Map<String, dynamic>;
    final original = (manifest['originals'] as Map)['api.dll'] as Map;
    expect(original['backup'], 'api.dll.bak');
    expect(original['adjacent'], isTrue);
    final storedOriginals = await Directory(paths.file('backups/patches'))
        .list(recursive: true)
        .where(
          (entity) =>
              entity is File && p.split(entity.path).contains('originals'),
        )
        .toList();
    expect(storedOriginals, isEmpty);

    await patching.executeUninstall(
      await patching.prepareUninstall(target(), installed.installation.id),
    );
    expect(await destination.readAsString(), 'first-original');
    expect(await backup.exists(), isFalse);
    expect(
      await File(p.join(game.path, 'added', 'config.ini')).exists(),
      isFalse,
    );
  });

  test('adjacent backup changes invalidate an install preview', () async {
    final original = File(p.join(game.path, 'api.dll'));
    final backup = File('${original.path}.bak');
    await original.writeAsString('original');
    final plan = await patching.prepareFiles(
      target(),
      {'api.dll': bytes('patch')},
      downloadId: 'backup-race',
      kind: 'test',
    );
    await backup.writeAsString('external-first-original');
    await expectLater(
      patching.executeInstall(plan),
      throwsA(isA<PatchPlanChangedException>()),
    );
    expect(await original.readAsString(), 'original');
    expect(await backup.readAsString(), 'external-first-original');
    expect(await patching.installedPatches(game.path), isEmpty);
  });

  test(
    'a backup appearing after the undo journal is retained on rejection',
    () async {
      final destination = File(p.join(game.path, 'api.dll'));
      final backup = File('${destination.path}.bak');
      await destination.writeAsString('original');
      final plan = await patching.prepareFiles(
        target(),
        {'api.dll': bytes('patch')},
        downloadId: 'journal-backup-collision',
        kind: 'test',
      );
      final context = _BeforeBackupTask(() {
        // Even matching bytes belong to the external creator, not this operation.
        backup.writeAsStringSync('original');
      });
      await expectLater(
        patching.executeInstall(plan, context: context),
        throwsA(isA<PatchPlanChangedException>()),
      );
      expect(await destination.readAsString(), 'original');
      expect(await backup.readAsString(), 'original');
      expect(await patching.installedPatches(game.path), isEmpty);
      await patching.recover(target());
      expect(await backup.readAsString(), 'original');
    },
  );

  for (final (description, content) in [
    ('matching', 'original'),
    ('empty', ''),
  ]) {
    test(
      'cancellation preserves an uncreated $description external backup',
      () async {
        final destination = File(p.join(game.path, 'api.dll'));
        final backup = File('${destination.path}.bak');
        await destination.writeAsString('original');
        final plan = await patching.prepareFiles(
          target(),
          {'api.dll': bytes('patch')},
          downloadId: 'cancel-uncreated-$description',
          kind: 'test',
        );
        late _BeforeBackupTask context;
        context = _BeforeBackupTask(() {
          backup.writeAsStringSync(content);
          context.task.cancellationRequested = true;
        });
        await expectLater(
          patching.executeInstall(plan, context: context),
          throwsA(isA<TaskCancelled>()),
        );
        expect(await destination.readAsString(), 'original');
        expect(await backup.exists(), isTrue);
        expect(await backup.readAsString(), content);
        expect(await patching.installedPatches(game.path), isEmpty);
        await patching.recover(target());
        expect(await backup.readAsString(), content);
      },
    );
  }

  test(
    'cancellation retains all pending external backups after one creation',
    () async {
      for (final name in ['first', 'second', 'third']) {
        await File(
          p.join(game.path, '$name.dll'),
        ).writeAsString('$name-original');
      }
      final plan = await patching.prepareFiles(
        target(),
        {
          for (final name in ['first', 'second', 'third'])
            '$name.dll': bytes('$name-patch'),
        },
        downloadId: 'cancel-pending-backups',
        kind: 'test',
      );
      final firstBackup = File(p.join(game.path, 'first.dll.bak'));
      final secondBackup = File(p.join(game.path, 'second.dll.bak'));
      final thirdBackup = File(p.join(game.path, 'third.dll.bak'));
      late _BeforeBackupTask context;
      context = _BeforeBackupTask(() {
        expect(firstBackup.readAsStringSync(), 'first-original');
        secondBackup.writeAsStringSync('second-original');
        thirdBackup.writeAsStringSync('');
        context.task.cancellationRequested = true;
      }, check: 3);
      await expectLater(
        patching.executeInstall(plan, context: context),
        throwsA(isA<TaskCancelled>()),
      );
      expect(await firstBackup.exists(), isFalse);
      expect(await secondBackup.exists(), isTrue);
      expect(await secondBackup.readAsString(), 'second-original');
      expect(await thirdBackup.exists(), isTrue);
      expect(await thirdBackup.readAsString(), '');
      for (final name in ['first', 'second', 'third']) {
        expect(
          await File(p.join(game.path, '$name.dll')).readAsString(),
          '$name-original',
        );
      }
      expect(await patching.installedPatches(game.path), isEmpty);
    },
  );

  test(
    'a creation collision retains later unprocessed external backups',
    () async {
      for (final name in ['first', 'second', 'third']) {
        await File(
          p.join(game.path, '$name.dll'),
        ).writeAsString('$name-original');
      }
      final plan = await patching.prepareFiles(
        target(),
        {
          for (final name in ['first', 'second', 'third'])
            '$name.dll': bytes('$name-patch'),
        },
        downloadId: 'collision-pending-backups',
        kind: 'test',
      );
      final firstBackup = File(p.join(game.path, 'first.dll.bak'));
      final secondBackup = File(p.join(game.path, 'second.dll.bak'));
      final thirdBackup = File(p.join(game.path, 'third.dll.bak'));
      final context = _BeforeBackupTask(() {
        firstBackup.writeAsStringSync('first-original');
        secondBackup.writeAsStringSync('second-original');
        thirdBackup.writeAsStringSync('');
      });
      await expectLater(
        patching.executeInstall(plan, context: context),
        throwsA(isA<PatchPlanChangedException>()),
      );
      expect(await firstBackup.readAsString(), 'first-original');
      expect(await secondBackup.exists(), isTrue);
      expect(await secondBackup.readAsString(), 'second-original');
      expect(await thirdBackup.exists(), isTrue);
      expect(await thirdBackup.readAsString(), '');
      for (final name in ['first', 'second', 'third']) {
        expect(
          await File(p.join(game.path, '$name.dll')).readAsString(),
          '$name-original',
        );
      }
      expect(await patching.installedPatches(game.path), isEmpty);
    },
  );

  test(
    'rollback preserves an externally changed newly created backup',
    () async {
      final destination = File(p.join(game.path, 'api.dll'));
      final backup = File('${destination.path}.bak');
      await destination.writeAsString('original');
      final failing = PatchingService(
        paths: paths,
        settings: settings,
        fileWriter: (file, data) async {
          await file.writeAsBytes(data);
          await backup.writeAsString('external-backup');
          throw const FileSystemException('failed game write');
        },
      );
      await expectLater(
        installFiles({'api.dll': 'patch'}, service: failing),
        throwsA(isA<FileSystemException>()),
      );
      expect(await destination.readAsString(), 'original');
      expect(await backup.readAsString(), 'external-backup');
      expect(await patching.installedPatches(game.path), isEmpty);
    },
  );

  test(
    'explicit recovery preserves an externally changed new backup',
    () async {
      final destination = File(p.join(game.path, 'api.dll'));
      final backup = File('${destination.path}.bak');
      await destination.writeAsString('original');
      late File recoveryFile;
      late Uint8List recoveryBytes;
      final failing = PatchingService(
        paths: paths,
        settings: settings,
        transactionHook: (phase) async {
          if (phase != PatchTransactionPhase.beforeCommit) return;
          final undo = await Directory(paths.file('backups/patches'))
              .list(recursive: true)
              .where(
                (entity) =>
                    entity is File &&
                    p.split(entity.path).contains('transactions') &&
                    entity.path.endsWith('.bin'),
              )
              .toList();
          recoveryFile = File(undo.single.path);
          recoveryBytes = await recoveryFile.readAsBytes();
          await recoveryFile.writeAsString('corrupt undo');
          await backup.writeAsString('external-backup');
          throw const FileSystemException('interrupted transaction');
        },
      );
      await expectLater(
        installFiles({'api.dll': 'patch'}, service: failing),
        throwsA(isA<FileSystemException>()),
      );
      expect(await destination.readAsString(), 'patch');
      await recoveryFile.writeAsBytes(recoveryBytes);
      await patching.recover(target());
      expect(await destination.readAsString(), 'original');
      expect(await backup.readAsString(), 'external-backup');
      expect(await patching.installedPatches(game.path), isEmpty);
    },
  );

  test('an archive cannot overwrite adjacent backup files', () async {
    final backup = File(p.join(game.path, 'api.dll.bak'));
    await backup.writeAsString('first-original');
    await expectLater(
      patching.prepareFiles(
        target(),
        {'api.dll': bytes('patch'), 'api.dll.bak': bytes('replacement')},
        downloadId: 'backup-collision',
        kind: 'test',
      ),
      throwsA(isA<FormatException>()),
    );
    expect(await backup.readAsString(), 'first-original');
    expect(await File(p.join(game.path, 'api.dll')).exists(), isFalse);
  });

  test('failed uninstall restores its consumed adjacent backup', () async {
    final destination = File(p.join(game.path, 'api.dll'));
    final backup = File('${destination.path}.bak');
    await destination.writeAsString('original');
    final installed = await installFiles({
      'api.dll': 'patch',
      'extra.ini': 'extra',
    });
    final failing = PatchingService(
      paths: paths,
      settings: settings,
      transactionHook: (phase) async {
        if (phase == PatchTransactionPhase.beforeCommit) {
          throw const FileSystemException('uninstall before-commit fault');
        }
      },
    );
    await expectLater(
      failing
          .prepareUninstall(target(), installed.installation.id)
          .then(failing.executeUninstall),
      throwsA(isA<FileSystemException>()),
    );
    expect(await destination.readAsString(), 'patch');
    expect(await backup.readAsString(), 'original');
    expect(await File(p.join(game.path, 'extra.ini')).readAsString(), 'extra');
    expect(await patching.installedPatches(game.path), hasLength(1));
    await patching.executeUninstall(
      await patching.prepareUninstall(target(), installed.installation.id),
    );
    expect(await destination.readAsString(), 'original');
    expect(await backup.exists(), isFalse);
  });

  test(
    'uninstall retains a backup changed by the restore write callback',
    () async {
      final destination = File(p.join(game.path, 'api.dll'));
      final backup = File('${destination.path}.bak');
      await destination.writeAsString('original');
      final installed = await installFiles({
        'api.dll': 'patch',
        'extra.ini': 'extra',
      });
      final restoring = PatchingService(
        paths: paths,
        settings: settings,
        fileWriter: (file, data) async {
          await file.writeAsBytes(data);
          if (p.equals(file.path, destination.path)) {
            await backup.writeAsString('external-after-restore');
          }
        },
      );
      final plan = await restoring.prepareUninstall(
        target(),
        installed.installation.id,
      );
      await expectLater(
        restoring.executeUninstall(plan),
        throwsA(isA<PatchPlanChangedException>()),
      );
      expect(await destination.readAsString(), 'patch');
      expect(await backup.exists(), isTrue);
      expect(await backup.readAsString(), 'external-after-restore');
      expect(
        await File(p.join(game.path, 'extra.ini')).readAsString(),
        'extra',
      );
      expect(await patching.installedPatches(game.path), hasLength(1));
    },
  );

  test(
    'missing adjacent original preserves only that file during uninstall',
    () async {
      final config = File(p.join(game.path, 'OnlineFix.ini'));
      final library = File(p.join(game.path, 'api.dll'));
      await config.writeAsString('original config');
      await library.writeAsString('original library');
      final installed = await installFiles({
        'OnlineFix.ini': 'patched config',
        'api.dll': 'patched library',
        'extra.ini': 'added',
      });
      await File('${config.path}.bak').delete();

      final plan = await patching.prepareUninstall(
        target(),
        installed.installation.id,
      );
      expect(plan.preservedFiles, ['OnlineFix.ini']);
      expect(plan.restoredFiles, ['api.dll']);
      expect(plan.removedFiles, ['extra.ini']);
      final result = await patching.executeUninstall(plan);
      expect(result.preservedFiles, 1);
      expect(result.restoredFiles, 1);
      expect(await config.readAsString(), 'patched config');
      expect(await library.readAsString(), 'original library');
      expect(await File('${library.path}.bak').exists(), isFalse);
      expect(await File(p.join(game.path, 'extra.ini')).exists(), isFalse);
      expect(await patching.installedPatches(game.path), isEmpty);
    },
  );

  test('missing adjacent original disables only its restore action', () async {
    final config = File(p.join(game.path, 'OnlineFix.ini'));
    await config.writeAsString('original config');
    final installed = await installFiles({
      'OnlineFix.ini': 'patched config',
      'extra.ini': 'added',
    });
    await File('${config.path}.bak').delete();
    await config.writeAsString('edited config');

    final snapshot = await patching.inspectFiles(
      target(),
      installed.installation.id,
    );
    final file = snapshot.files.singleWhere(
      (file) => file.path == 'OnlineFix.ini',
    );
    expect(file.canRestore, isFalse);
    expect(file.canReapply, isTrue);
    final plan = await patching.prepareFileChange(snapshot, {
      'OnlineFix.ini',
    }, PatchFileAction.reapply);
    await patching.executeFileChange(plan);
    expect(await config.readAsString(), 'patched config');
    expect(await File('${config.path}.bak').exists(), isFalse);
    expect(await File(p.join(game.path, 'extra.ini')).readAsString(), 'added');
  });

  test(
    'a missing backup does not block uninstall after a file was restored',
    () async {
      final config = File(p.join(game.path, 'OnlineFix.ini'));
      await config.writeAsString('original config');
      final installed = await installFiles({
        'OnlineFix.ini': 'patched config',
        'extra.ini': 'added',
      });
      await patching.executeFileChange(
        await patching.prepareFileChange(
          await patching.inspectFiles(target(), installed.installation.id),
          {'OnlineFix.ini'},
          PatchFileAction.restore,
        ),
      );
      await File('${config.path}.bak').delete();
      final plan = await patching.prepareUninstall(
        target(),
        installed.installation.id,
      );
      await patching.executeUninstall(plan);
      expect(await config.readAsString(), 'original config');
      expect(await File(p.join(game.path, 'extra.ini')).exists(), isFalse);
      expect(await patching.installedPatches(game.path), isEmpty);
    },
  );

  test(
    'a backup removed after inspection skips only that file restore',
    () async {
      final config = File(p.join(game.path, 'OnlineFix.ini'));
      await config.writeAsString('original config');
      final installed = await installFiles({
        'OnlineFix.ini': 'patched config',
        'extra.ini': 'added',
      });
      final snapshot = await patching.inspectFiles(
        target(),
        installed.installation.id,
      );
      await File('${config.path}.bak').delete();
      final manifest = File(p.join(game.path, managedPatchManifestFileName));
      final before = await manifest.readAsString();
      final plan = await patching.prepareFileChange(snapshot, {
        'OnlineFix.ini',
      }, PatchFileAction.restore);
      expect(plan.paths, isEmpty);
      expect(plan.preservedFiles, ['OnlineFix.ini']);
      expect(await patching.executeFileChange(plan), isFalse);
      expect(await config.readAsString(), 'patched config');
      expect(await manifest.readAsString(), before);
    },
  );

  test('corrupt adjacent originals prevent uninstall before writes', () async {
    final destination = File(p.join(game.path, 'api.dll'));
    await destination.writeAsString('original');
    final installed = await installFiles({
      'api.dll': 'patch',
      'extra.ini': 'extra',
    });
    await File('${destination.path}.bak').writeAsString('corrupt');
    await expectLater(
      patching.prepareUninstall(target(), installed.installation.id),
      throwsA(isA<FileSystemException>()),
    );
    expect(await destination.readAsString(), 'patch');
    expect(await File(p.join(game.path, 'extra.ini')).readAsString(), 'extra');
    expect(await patching.installedPatches(game.path), hasLength(1));
  });

  test(
    'published v4 original records still restore their recorded snapshot',
    () async {
      final destination = File(p.join(game.path, 'api.dll'));
      await destination.writeAsString('original');
      final installed = await installFiles({'api.dll': 'patch'});
      final manifestFile = File(
        p.join(game.path, managedPatchManifestFileName),
      );
      final manifest =
          jsonDecode(await manifestFile.readAsString()) as Map<String, dynamic>;
      final original = (manifest['originals'] as Map)['api.dll'] as Map;
      final storageRoot =
          (await Directory(paths.file('backups/patches'))
                  .list(followLinks: false)
                  .where((entity) => entity is Directory)
                  .toList())
              .single;
      final recorded = File(
        p.join(storageRoot.path, 'originals', 'published.bin'),
      );
      await recorded.parent.create(recursive: true);
      await recorded.writeAsString('original');
      await File('${destination.path}.bak').delete();
      original.remove('adjacent');
      original['backup'] = p.join('originals', 'published.bin');
      await manifestFile.writeAsString(jsonEncode(manifest));
      await patching.executeUninstall(
        await patching.prepareUninstall(target(), installed.installation.id),
      );
      expect(await destination.readAsString(), 'original');
      expect(await File('${destination.path}.bak').exists(), isFalse);
      expect(await recorded.exists(), isFalse);
      expect(await manifestFile.exists(), isFalse);
    },
  );

  test(
    'arbitrary stack removal replays deployed snapshots instead of archives',
    () async {
      await File(p.join(game.path, 'api.dll')).writeAsString('original');
      final source = await _writeArchive(temporary, 'first.zip', {
        'api.dll': 'first',
      });
      final first = await patching
          .prepareArchive(
            PatchTarget(appId: 123, directory: game.path, gameVersion: '100'),
            source.path,
            downloadId: 'first',
            archiveSha256: (await sha256.bind(source.openRead()).first)
                .toString(),
            kind: 'test',
          )
          .then(patching.executeInstall);
      final middle = await installFiles({'api.dll': 'middle'}, id: 'middle');
      final top = await installFiles({'api.dll': 'top'}, id: 'top');
      await source.writeAsString('replaced archive');
      await patching.executeUninstall(
        await patching.prepareUninstall(target(), middle.installation.id),
      );
      expect(await File(p.join(game.path, 'api.dll')).readAsString(), 'top');
      await source.delete();
      await patching.executeUninstall(
        await patching.prepareUninstall(target(), top.installation.id),
      );
      expect(await File(p.join(game.path, 'api.dll')).readAsString(), 'first');
      await patching.executeUninstall(
        await patching.prepareUninstall(target(), first.installation.id),
      );
      expect(
        await File(p.join(game.path, 'api.dll')).readAsString(),
        'original',
      );
    },
  );

  test(
    'querying a running operation is pure and other instances cannot recover it',
    () async {
      await File(p.join(game.path, 'api.dll')).writeAsString('original');
      final entered = Completer<void>(), resume = Completer<void>();
      var writes = 0;
      final service = PatchingService(
        paths: paths,
        settings: settings,
        fileWriter: (file, data) async {
          await file.parent.create(recursive: true);
          await file.writeAsBytes(data);
          if (++writes == 1) {
            entered.complete();
            await resume.future;
          }
        },
      );
      final operation = installFiles({
        'api.dll': 'patched',
        'extra.ini': 'extra',
      }, service: service);
      await entered.future;
      try {
        expect(await patching.installedPatches(game.path, appId: 123), isEmpty);
        expect(patching.isOperating(target()), isTrue);
        await expectLater(patching.recover(target()), throwsStateError);
        final plan = await patching.prepareFiles(
          target(),
          {'other': bytes('other')},
          downloadId: 'other',
          kind: 'test',
        );
        await expectLater(patching.executeInstall(plan), throwsStateError);
      } on PatchRecoveryRequiredException {
        // Preparation also refuses an uncommitted journal; no files are modified.
      } finally {
        resume.complete();
      }
      await operation;
      expect(
        await File(p.join(game.path, 'api.dll')).readAsString(),
        'patched',
      );
      expect(
        await File(p.join(game.path, 'extra.ini')).readAsString(),
        'extra',
      );
      expect(
        await patching.installedPatches(game.path, appId: 123),
        hasLength(1),
      );
    },
  );

  test(
    'same resource is idempotent and update removes obsolete files',
    () async {
      await File(p.join(game.path, 'api.dll')).writeAsString('original');
      await File(p.join(game.path, 'old.ini')).writeAsString('old-original');
      final first = await installFiles({
        'api.dll': 'v1',
        'old.ini': 'v1',
        'obsolete.ini': 'added',
      });
      final repeated = await installFiles({
        'api.dll': 'v1',
        'old.ini': 'v1',
        'obsolete.ini': 'added',
      });
      expect(repeated.isNoOp, isTrue);
      expect(repeated.installation.id, first.installation.id);
      expect(await patching.installedPatches(game.path), hasLength(1));
      final plan = await patching.prepareFiles(
        target(),
        {'api.dll': bytes('v2'), 'new.ini': bytes('new')},
        downloadId: 'test',
        kind: 'test',
      );
      expect(plan.preview.removedFiles, ['obsolete.ini']);
      expect(plan.preview.restoredFiles, ['old.ini']);
      final updated = await patching.executeInstall(plan);
      expect(updated.installation.id, first.installation.id);
      expect(await patching.installedPatches(game.path), hasLength(1));
      expect(await File(p.join(game.path, 'api.dll')).readAsString(), 'v2');
      expect(
        await File(p.join(game.path, 'old.ini')).readAsString(),
        'old-original',
      );
      expect(await File(p.join(game.path, 'obsolete.ini')).exists(), isFalse);
      await patching.executeUninstall(
        await patching.prepareUninstall(target(), updated.installation.id),
      );
      expect(
        await File(p.join(game.path, 'api.dll')).readAsString(),
        'original',
      );
      expect(await File(p.join(game.path, 'new.ini')).exists(), isFalse);
    },
  );

  test(
    'updating a lower layer keeps the top layer and replays the new lower snapshot',
    () async {
      await File(p.join(game.path, 'api.dll')).writeAsString('original');
      final lower = await installFiles({'api.dll': 'lower-v1'}, id: 'lower');
      final upper = await installFiles({'api.dll': 'upper'}, id: 'upper');
      await installFiles({'api.dll': 'lower-v2'}, id: 'lower');
      expect(await File(p.join(game.path, 'api.dll')).readAsString(), 'upper');
      await patching.executeUninstall(
        await patching.prepareUninstall(target(), upper.installation.id),
      );
      expect(
        await File(p.join(game.path, 'api.dll')).readAsString(),
        'lower-v2',
      );
      await patching.executeUninstall(
        await patching.prepareUninstall(target(), lower.installation.id),
      );
      expect(
        await File(p.join(game.path, 'api.dll')).readAsString(),
        'original',
      );
    },
  );

  test('external edits and newly official files survive uninstall', () async {
    final installed = await installFiles({
      'helper.dll': 'patch',
      'untouched.ini': 'patch',
    });
    await File(p.join(game.path, 'helper.dll')).writeAsString('new-official');
    final plan = await patching.prepareUninstall(
      target('200'),
      installed.installation.id,
    );
    expect(plan.versionChanged, isTrue);
    expect(plan.preservedFiles, ['helper.dll']);
    final result = await patching.executeUninstall(plan);
    expect(result.backupInvalidated, isTrue);
    expect(result.versionChanged, isTrue);
    expect(result.preservedFiles, 1);
    expect(
      await File(p.join(game.path, 'helper.dll')).readAsString(),
      'new-official',
    );
    expect(await File(p.join(game.path, 'untouched.ini')).exists(), isFalse);
  });

  test(
    'a modified added file survives uninstall even without a Build change',
    () async {
      final installed = await installFiles({'helper.dll': 'patch'});
      await File(p.join(game.path, 'helper.dll')).writeAsString('user-change');
      final plan = await patching.prepareUninstall(
        target(),
        installed.installation.id,
      );
      expect(plan.preservedFiles, ['helper.dll']);
      final result = await patching.executeUninstall(plan);
      expect(result.preservedFiles, 1);
      expect(result.versionChanged, isFalse);
      expect(
        await File(p.join(game.path, 'helper.dll')).readAsString(),
        'user-change',
      );
    },
  );

  test('known mismatching Build is blocked before the first install', () async {
    await expectLater(
      patching.prepareFiles(
        target(),
        {'api.dll': bytes('bad')},
        downloadId: 'wrong-build',
        kind: 'vm',
        buildId: '200',
      ),
      throwsA(isA<PatchVersionChangedException>()),
    );
    expect(await File(p.join(game.path, 'api.dll')).exists(), isFalse);
  });

  test('target and package changes invalidate an existing preview', () async {
    await File(p.join(game.path, 'api.dll')).writeAsString('original');
    final first = await patching.prepareFiles(
      target(),
      {'api.dll': bytes('patch')},
      downloadId: 'first',
      kind: 'test',
    );
    await File(
      p.join(game.path, 'api.dll'),
    ).writeAsString('edited-after-preview');
    await expectLater(
      patching.executeInstall(first),
      throwsA(isA<PatchPlanChangedException>()),
    );
    final source = await _writeArchive(temporary, 'changed.zip', {
      'extra.ini': 'extra',
    });
    final plan = await patching.prepareArchive(
      target(),
      source.path,
      downloadId: 'archive',
      archiveSha256: (await sha256.bind(source.openRead()).first).toString(),
      kind: 'test',
    );
    await _writeArchive(temporary, 'changed.zip', {'extra.ini': 'different'});
    await expectLater(
      patching.executeInstall(plan),
      throwsA(isA<PatchPlanChangedException>()),
    );
    expect(await File(p.join(game.path, 'extra.ini')).exists(), isFalse);
  });

  test(
    'resolved target rechecks the actual installed Build at execution',
    () async {
      final library = await Directory(p.join(temporary.path, 'Steam')).create();
      final appManifest = File(
        p.join(library.path, 'steamapps', 'appmanifest_123.acf'),
      );
      await appManifest.parent.create(recursive: true);
      await appManifest.writeAsString(
        '"AppState" { "appid" "123" "buildid" "100" }',
      );
      final resolved = await patching.resolveTarget(
        GameEntry(
          appId: 123,
          name: 'Test',
          installPath: game.path,
          libraryPath: library.path,
        ),
      );
      final plan = await patching.prepareFiles(
        resolved,
        {'api.dll': bytes('patch')},
        downloadId: 'test',
        kind: 'test',
      );
      await appManifest.writeAsString(
        '"AppState" { "appid" "123" "buildid" "200" }',
      );
      await expectLater(
        patching.executeInstall(plan),
        throwsA(isA<PatchPlanChangedException>()),
      );
      expect(await File(p.join(game.path, 'api.dll')).exists(), isFalse);
    },
  );

  test(
    'a corrupt deployment snapshot blocks uninstall before any writes',
    () async {
      await File(p.join(game.path, 'api.dll')).writeAsString('original');
      await installFiles({'api.dll': 'lower'}, id: 'lower');
      final upper = await installFiles({'api.dll': 'upper'}, id: 'upper');
      final manifest =
          jsonDecode(
                await File(
                  p.join(game.path, managedPatchManifestFileName),
                ).readAsString(),
              )
              as Map<String, dynamic>;
      final lower =
          (manifest['installations'] as List).first as Map<String, dynamic>;
      final relative =
          ((lower['deployed'] as Map).values.first as Map)['snapshot']
              as String;
      final snapshots = Directory(paths.file('backups/patches'));
      final saved =
          (await snapshots
                  .list(recursive: true)
                  .where((file) => file is File && file.path.endsWith(relative))
                  .toList())
              .single;
      await File(saved.path).writeAsString('corrupt');
      await expectLater(
        patching.prepareUninstall(target(), upper.installation.id),
        throwsA(isA<FileSystemException>()),
      );
      expect(await File(p.join(game.path, 'api.dll')).readAsString(), 'upper');
      expect(await patching.installedPatches(game.path), hasLength(2));
    },
  );

  test(
    'precommit failure rolls back and postcommit cleanup failure preserves success',
    () async {
      await File(p.join(game.path, 'api.dll')).writeAsString('original');
      final precommit = PatchingService(
        paths: paths,
        settings: settings,
        transactionHook: (phase) async {
          if (phase == PatchTransactionPhase.beforeCommit) {
            throw const FileSystemException('precommit fault');
          }
        },
      );
      await expectLater(
        installFiles({'api.dll': 'patch', 'extra': 'new'}, service: precommit),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        await File(p.join(game.path, 'api.dll')).readAsString(),
        'original',
      );
      expect(await File(p.join(game.path, 'extra')).exists(), isFalse);
      expect(await patching.installedPatches(game.path), isEmpty);
      final cleanup = PatchingService(
        paths: paths,
        settings: settings,
        transactionHook: (phase) async {
          if (phase == PatchTransactionPhase.afterCommit) {
            throw const FileSystemException('cleanup fault');
          }
        },
      );
      final installed = await installFiles({
        'api.dll': 'committed',
      }, service: cleanup);
      expect(installed.cleanupPending, isTrue);
      expect(
        await File(p.join(game.path, 'api.dll')).readAsString(),
        'committed',
      );
      expect(await patching.installedPatches(game.path), hasLength(1));
      await expectLater(
        patching.prepareUninstall(target(), installed.installation.id),
        throwsA(isA<PatchRecoveryRequiredException>()),
      );
      await patching.recover(target());
      expect(
        await File(p.join(game.path, 'api.dll')).readAsString(),
        'committed',
      );
      await patching.executeUninstall(
        await patching.prepareUninstall(target(), installed.installation.id),
      );
      expect(
        await File(p.join(game.path, 'api.dll')).readAsString(),
        'original',
      );
    },
  );

  test('moving base storage preserves deployed snapshot references', () async {
    await File(p.join(game.path, 'api.dll')).writeAsString('original');
    final first = await installFiles({'api.dll': 'first'}, id: 'first');
    final second = await installFiles({'api.dll': 'second'}, id: 'second');
    final old = Directory(paths.root);
    final moved = p.join(temporary.path, 'moved-data');
    await old.rename(moved);
    paths.configureBasePath(moved);
    await patching.executeUninstall(
      await patching.prepareUninstall(target(), second.installation.id),
    );
    expect(await File(p.join(game.path, 'api.dll')).readAsString(), 'first');
    await patching.executeUninstall(
      await patching.prepareUninstall(target(), first.installation.id),
    );
    expect(await File(p.join(game.path, 'api.dll')).readAsString(), 'original');
  });

  test(
    'failed recovery retains evidence and only explicit recovery restores files',
    () async {
      await File(p.join(game.path, 'api.dll')).writeAsString('original');
      late File recoveryFile;
      late Uint8List recoveryBytes;
      final broken = PatchingService(
        paths: paths,
        settings: settings,
        transactionHook: (phase) async {
          if (phase != PatchTransactionPhase.beforeCommit) return;
          final files = await Directory(paths.file('backups/patches'))
              .list(recursive: true)
              .where(
                (e) =>
                    e is File &&
                    e.path.contains(
                      '${p.separator}transactions${p.separator}',
                    ) &&
                    e.path.endsWith('.bin'),
              )
              .toList();
          recoveryFile = File(files.single.path);
          recoveryBytes = await recoveryFile.readAsBytes();
          await recoveryFile.writeAsString('corrupt undo');
          throw const FileSystemException('crash before commit');
        },
      );
      await expectLater(
        installFiles({'api.dll': 'uncommitted'}, service: broken),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        await File(p.join(game.path, 'api.dll')).readAsString(),
        'uncommitted',
      );
      expect(await patching.installedPatches(game.path), isEmpty);
      await expectLater(
        patching.recover(target()),
        throwsA(isA<FileSystemException>()),
      );
      expect(await recoveryFile.exists(), isTrue);
      expect(
        await File(p.join(game.path, 'api.dll')).readAsString(),
        'uncommitted',
      );
      await recoveryFile.writeAsBytes(recoveryBytes, flush: true);
      await patching.recover(target());
      expect(
        await File(p.join(game.path, 'api.dll')).readAsString(),
        'original',
      );
      expect(await recoveryFile.exists(), isFalse);
      final installed = await installFiles({'api.dll': 'after-recovery'});
      expect(installed.installation.files, ['api.dll']);
    },
  );

  test('cancellation before commit restores all written files', () async {
    await File(p.join(game.path, 'api.dll')).writeAsString('original');
    final task = TaskProgress('patch', 'Patch');
    final context = TaskContext(task, () {});
    final cancelling = PatchingService(
      paths: paths,
      settings: settings,
      fileWriter: (file, data) async {
        await file.parent.create(recursive: true);
        await file.writeAsBytes(data);
        task.cancellationRequested = true;
      },
    );
    final plan = await cancelling.prepareFiles(
      target(),
      {'api.dll': bytes('patch'), 'extra': bytes('extra')},
      downloadId: 'cancel',
      kind: 'test',
    );
    await expectLater(
      cancelling.executeInstall(plan, context: context),
      throwsA(isA<TaskCancelled>()),
    );
    expect(await File(p.join(game.path, 'api.dll')).readAsString(), 'original');
    expect(await File(p.join(game.path, 'extra')).exists(), isFalse);
    expect(await File(p.join(game.path, 'api.dll.bak')).exists(), isFalse);
    expect(await patching.installedPatches(game.path), isEmpty);
  });

  test(
    'snapshot changes between uninstall preview and execution block all writes',
    () async {
      await File(p.join(game.path, 'api.dll')).writeAsString('original');
      await installFiles({'api.dll': 'lower'}, id: 'lower');
      final upper = await installFiles({'api.dll': 'upper'}, id: 'upper');
      final plan = await patching.prepareUninstall(
        target(),
        upper.installation.id,
      );
      final snapshotFiles = await Directory(paths.file('backups/patches'))
          .list(recursive: true)
          .where(
            (file) =>
                file is File &&
                file.path.contains('${p.separator}deployments${p.separator}'),
          )
          .toList();
      for (final file in snapshotFiles) {
        if (await File(file.path).readAsString() == 'lower') {
          await File(file.path).writeAsString('changed snapshot');
        }
      }
      await expectLater(
        patching.executeUninstall(plan),
        throwsA(isA<PatchPlanChangedException>()),
      );
      expect(await File(p.join(game.path, 'api.dll')).readAsString(), 'upper');
      expect(await patching.installedPatches(game.path), hasLength(2));
    },
  );

  test(
    'archive capability does not advertise unverified or multipart formats',
    () {
      expect(supportsPatchArchive('package.zip', password: 'password'), isTrue);
      expect(supportsPatchArchive('package.tar.gz'), isTrue);
      for (final path in [
        'package.7z.001',
        'package.part1.rar',
        'package.zip.001',
        'package.z01',
        'package.r00',
        'installer.exe',
        'source.vbs',
      ]) {
        expect(supportsPatchArchive(path), isFalse, reason: path);
      }
      expect(
        supportsPatchArchive('package.7z', password: 'secret'),
        Platform.isWindows,
      );
      expect(
        supportsPatchArchive('package.rar', password: 'secret'),
        Platform.isWindows,
      );
    },
  );

  test(
    'ticket parser validates lengths, embedded AppID and does not echo secrets',
    () {
      final app = Uint8List(24);
      ByteData.sublistView(app)
        ..setUint32(8, 1234, Endian.little)
        ..setUint32(16, 480, Endian.little);
      final ticket = AuthorizationTicket(
        appId: 480,
        steamId: BigInt.from(1234),
        appTicket: app,
        eTicket: Uint8List.fromList([2, 3]),
      );
      final parsed = AuthorizationTicket.parse(ticket.exportText());
      expect(parsed.appId, 480);
      expect(parsed.steamId, BigInt.from(1234));
      expect(ticket.exportText(), startsWith('appid: 480\n'));
      expect(
        AuthorizationTicket.parse(
          '\uFEFF${ticket.exportText()}# Game name: fixture\n'
          '// other metadata\n',
        ).appId,
        480,
      );
      expect(
        AuthorizationTicket.parse(
          'Extracted by FlSteamLua. Use the ticket before it expires.\n'
          '${ticket.exportText()}',
        ).appId,
        480,
      );
      expect(
        () => AuthorizationTicket.parse(
          ticket.exportText().replaceFirst('24 bytes', '23 bytes'),
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => AuthorizationTicket.parse(
          ticket.exportText().replaceFirst('appid: 480', 'appid: 999'),
        ),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test('ticket parser supports descriptor and unaligned AppID offsets', () {
    final app = Uint8List(64);
    final data = ByteData.sublistView(app)
      ..setUint32(0, 50, Endian.little)
      ..setUint32(4, 4, Endian.little)
      ..setUint32(8, 1234, Endian.little)
      ..setUint32(50, 4115450, Endian.little);
    final ticket = AuthorizationTicket(
      appId: 4115450,
      steamId: BigInt.from(1234),
      appTicket: app,
      eTicket: Uint8List.fromList([1]),
    );
    expect(AuthorizationTicket.parse(ticket.exportText()).appId, 4115450);

    data
      ..setUint32(0, 0, Endian.little)
      ..setUint32(4, 0, Endian.little);
    expect(AuthorizationTicket.parse(ticket.exportText()).appId, 4115450);
  });

  test('CW v3 authorization files round-trip without plaintext tickets', () {
    final app = Uint8List(24);
    ByteData.sublistView(app)
      ..setUint32(8, 222, Endian.little)
      ..setUint32(16, 480, Endian.little);
    final source = AuthorizationTicket(
      appId: 480,
      steamId: BigInt.from(222),
      appTicket: app,
      eTicket: Uint8List.fromList([8, 9, 10]),
    );
    final encoded = CwAuthorizationFile.encode(
      source,
      createdAt: DateTime.utc(2026, 11, 14),
      iv: Uint8List.fromList(List.generate(16, (index) => index)),
    );
    final parsed = parseAuthorizationTicketFile('480.cw', encoded);

    expect(encoded.length % 16, 0);
    expect(
      utf8.decode(encoded, allowMalformed: true),
      isNot(contains('appticket')),
    );
    expect(parsed.appId, 480);
    expect(parsed.steamId, BigInt.from(222));
    expect(parsed.appTicket, app);
    expect(parsed.eTicket, [8, 9, 10]);
    expect(parsed.source, AuthorizationTicketSource.cw);
    expect(parsed.formatVersion, '3.0');
    expect(parsed.createdAt, DateTime.utc(2026, 11, 14));
    expect(
      parsed.expiresAt,
      DateTime.utc(2026, 11, 14).add(const Duration(minutes: 30)),
    );
  });

  test('CW parser rejects truncated and damaged authorization files', () {
    expect(
      () => CwAuthorizationFile.parse(Uint8List(32)),
      throwsA(
        isA<CwAuthorizationException>().having(
          (error) => error.failure,
          'failure',
          CwAuthorizationFailure.invalidFile,
        ),
      ),
    );
    expect(
      () => CwAuthorizationFile.parse(
        Uint8List.fromList(List.generate(64, (index) => index)),
      ),
      throwsA(
        isA<CwAuthorizationException>().having(
          (error) => error.failure,
          'failure',
          CwAuthorizationFailure.decrypt,
        ),
      ),
    );
  });

  test(
    'authorization records persist metadata without credential payloads',
    () async {
      final store = TicketAuthorizationRecordStore(paths: paths, maxRecords: 2);
      final base = DateTime.utc(2026, 11, 14, 12);
      for (var appId = 480; appId < 483; appId++) {
        await store.add(
          TicketAuthorizationRecord(
            appId: appId,
            gameName: 'Game $appId',
            steamId: '76561198000000000',
            source: AuthorizationTicketSource.cw,
            appliedAt: base.add(Duration(minutes: appId - 480)),
            identitySynchronized: false,
            formatVersion: '3.0',
            ticketCreatedAt: base,
            ticketExpiresAt: base.add(const Duration(minutes: 30)),
          ),
        );
      }
      final records = await TicketAuthorizationRecordStore(paths: paths).load();
      expect(records.map((record) => record.appId), [482, 481]);
      final json = await File(
        paths.file('data/authorization-records.json'),
      ).readAsString();
      expect(json, isNot(contains('AppTicket')));
      expect(json, isNot(contains('ETicket')));
      expect(json, isNot(contains('app_ticket')));
      expect(json, isNot(contains('ticketHex')));
    },
  );

  test('ticket registry write failure restores both prior values', () async {
    final registry = _FakeRegistry();
    final store = TicketAuthorizationStore(
      paths: paths,
        library: library,
      registry: registry,
      protect: (text) => text,
      unprotect: (text) => text,
    );
    final before = registry.values.map(
      (key, value) => MapEntry(key, Uint8List.fromList(value!)),
    );
    registry.failNextEncryptedWrite = true;
    await expectLater(
      store.apply(
        AuthorizationTicket(
          appId: 480,
          steamId: BigInt.one,
          appTicket: Uint8List.fromList([9]),
          eTicket: Uint8List.fromList([8]),
        ),
      ),
      throwsStateError,
    );
    expect(registry.values, before);
    expect(registry.steamId, '123');
  });

  test('ticket replacement preserves the cached identity by default', () async {
    final registry = _FakeRegistry();
    final store = TicketAuthorizationStore(paths: paths,
        library: library, registry: registry);
    await store.apply(
      AuthorizationTicket(
        appId: 480,
        steamId: BigInt.from(456),
        appTicket: Uint8List.fromList([9]),
        eTicket: Uint8List.fromList([8]),
      ),
    );
    expect(registry.steamId, '123');
  });
}

class _BeforeBackupTask extends TaskContext {
  _BeforeBackupTask(this.beforeBackup, {this.check = 2})
    : super(TaskProgress('backup-collision', 'Install'), () {});

  final void Function() beforeBackup;
  final int check;
  var _checks = 0;

  @override
  void checkCancelled() {
    if (++_checks == check) beforeBackup();
    super.checkCancelled();
  }
}

Future<File> _writeArchive(
  Directory directory,
  String name,
  Map<String, String> files,
) async {
  final archive = Archive();
  for (final entry in files.entries) {
    final bytes = utf8.encode(entry.value);
    archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
  }
  final file = File(p.join(directory.path, name));
  await file.writeAsBytes(ZipEncoder().encode(archive));
  return file;
}

class _FakeRegistry implements TicketRegistry {
  String? steamId = '123';
  @override
  String? readSteamId(int appId) => steamId;
  @override
  void writeSteamId(int appId, String? value) {
    steamId = value;
  }

  final values = <String, Uint8List?>{
    'AppTicket': Uint8List.fromList([1]),
    'ETicket': Uint8List.fromList([2]),
  };
  bool failNextEncryptedWrite = false;
  @override
  Map<String, Uint8List?> read(int appId) => Map.of(values);
  @override
  void write(int appId, String name, Uint8List? bytes) {
    if (name == 'ETicket' && failNextEncryptedWrite) {
      failNextEncryptedWrite = false;
      throw StateError('injected write failure');
    }
    values[name] = bytes;
  }
}
