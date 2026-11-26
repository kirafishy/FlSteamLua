import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:archive/archive.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/patching/game_patch_source.dart';
import 'package:fl_steam_lua/features/patching/patch_download_store.dart';
import 'package:fl_steam_lua/features/patching/patch_library.dart';
import 'package:fl_steam_lua/features/patching/patching_service.dart';
import 'package:fl_steam_lua/features/tools/online/online_services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temporary;
  late AppPaths paths;
  late OnlineFixService onlineFix;
  late PatchLibrary library;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('flsteam-patch-library-');
    paths = AppPaths(p.join(temporary.path, 'app'));
    onlineFix = OnlineFixService(
      paths: paths,
      requestGap: Duration.zero,
      client: MockClient((request) async => http.Response.bytes([7, 8], 200)),
    );
    library = PatchLibrary(paths: paths, onlineFix: onlineFix);
  });

  tearDown(() async {
    library.dispose();
    onlineFix.dispose();
    await temporary.delete(recursive: true);
  });

  Future<File> localFile(String name, List<int> bytes) async =>
      File(p.join(temporary.path, name)).writeAsBytes(bytes);

  test(
    'local imports own their copy and retain immutable content versions',
    () async {
      final input = await localFile('local.zip', [1, 2]);
      final first = await library.importArchive(input.path, appId: 123);
      await input.writeAsBytes([3, 4]);
      final second = await library.importArchive(input.path, appId: 123);
      await input.delete();

      expect(first.id, isNot(second.id));
      expect(first.resourceId, second.resourceId);
      expect(first.archiveRelativePath, isNot(second.archiveRelativePath));
      expect(await library.archiveFile(first).readAsBytes(), [1, 2]);
      expect(await library.archiveFile(second).readAsBytes(), [3, 4]);
      expect((await library.downloads.forApp(123)).length, 2);
      final json = await library.downloads.file.readAsString();
      expect(json, isNot(contains(temporary.path)));
      expect(jsonDecode(json)['records'][0], isNot(contains('archivePath')));
    },
  );

  test(
    'parallel libraries serialize inventory and share identical content',
    () async {
      final other = PatchLibrary(paths: paths, onlineFix: onlineFix);
      try {
        final files = await Future.wait([
          for (var index = 0; index < 12; index++)
            localFile('package-$index.zip', [1, 2, 3]),
        ]);
        final records = await Future.wait([
          for (var index = 0; index < files.length; index++)
            (index.isEven ? library : other).importArchive(files[index].path),
        ]);
        expect((await library.downloads.load()).length, 12);
        expect(
          records.map((record) => record.archiveRelativePath).toSet(),
          hasLength(1),
        );
        final archive = library.archiveFile(records.first);
        await library.remove(records.first);
        expect(await archive.exists(), isTrue);
        for (final record in records.skip(1)) {
          await other.remove(record);
        }
        expect(await library.downloads.load(), isEmpty);
        expect(await archive.exists(), isFalse);
      } finally {
        other.dispose();
      }
    },
  );

  test(
    'online fix stays unbound and keeps source, instructions and password',
    () async {
      const file = OnlineFixFile(
        name: 'fix.zip',
        url: 'https://files.test/fix.zip',
      );
      const detail = OnlineFixDetail(
        entry: OnlineFixEntry(
          title: 'Online game',
          url: 'https://source.test/game',
        ),
        instructions: 'Install after reading the notes.',
        directoryUrl: 'https://files.test/directory/',
        files: [file],
      );
      var notifications = 0;
      library.addListener(() => notifications++);
      final record = await library.downloadOnlineFix(
        detail,
        file,
        detail.directoryUrl,
      );
      expect(record.appId, isNull);
      expect(record.source, PatchSource.onlineFix);
      expect(record.kind, GamePatchKind.fix);
      expect(record.instructions, contains(detail.instructions));
      expect(record.instructions, contains(detail.entry.url));
      expect(record.password, 'online-fix.me');
      final bound = await library.bind(record, 123);
      expect(bound.appId, 123);
      final repeated = await library.downloadOnlineFix(
        detail,
        file,
        detail.directoryUrl,
      );
      expect(repeated.id, bound.id);
      expect(repeated.appId, 123);
      expect(await library.downloads.load(), hasLength(1));
      expect(notifications, 3);
    },
  );

  test(
    'relative archive references follow a moved downloads directory',
    () async {
      final input = await localFile('moving.zip', [1, 2]);
      final record = await library.importArchive(input.path);
      final before = library.archiveFile(record);
      final relocated = p.join(temporary.path, 'relocated-downloads');
      await paths.directory('downloads').rename(relocated);
      paths.configureStorageLocations({'downloads': relocated});
      final loaded = (await library.downloads.load()).single;
      expect(library.archiveFile(loaded).path, isNot(before.path));
      expect(await library.archiveFile(loaded).readAsBytes(), [1, 2]);
    },
  );

  test(
    'inventory failure retains the received file and can retry registration',
    () async {
      final input = await localFile('recover.zip', [5, 6]);
      await library.downloads.file.parent.create(recursive: true);
      await library.downloads.file.writeAsString('invalid inventory');
      final task = TaskContext(TaskProgress('fixture', 'Download'), () {});
      late PatchInventoryException failure;
      try {
        await library.importArchive(input.path, appId: 123, context: task);
        fail('Registration must fail with a corrupt inventory');
      } on PatchInventoryException catch (error) {
        failure = error;
      }
      expect(await File(failure.savedPath).readAsBytes(), [5, 6]);
      expect(task.task.outputPath, failure.savedPath);
      expect(failure.record.source, PatchSource.local);
      await library.downloads.file.delete();
      final saved = await library.retryRegistration(failure, context: task);
      expect(saved.appId, 123);
      expect(await library.archiveFile(saved).readAsBytes(), [5, 6]);
      expect(task.task.outputPath, library.archiveFile(saved).path);
      expect(await library.downloads.load(), hasLength(1));
    },
  );

  test(
    'scripts retain their purpose and are not ordinary installable packages',
    () async {
      final input = await localFile(
        'configuration.vbs',
        utf8.encode('script text'),
      );
      final record = await library.importArchive(input.path);
      expect(record.kind, GamePatchKind.vbs);
      expect(record.isConfigurationScript, isTrue);
      expect(record.appId, isNull);
    },
  );

  test(
    'content filenames retain multi-volume and unsupported format identity',
    () async {
      for (final suffix in [
        '.part1.rar',
        '.001',
        '.z01',
        '.r00',
        '.exe',
        '.tar.gz',
      ]) {
        final file = await localFile('package$suffix', [1, 2]);
        final record = await library.importArchive(file.path);
        expect(record.archiveRelativePath, endsWith(suffix));
        expect(record.name, 'package$suffix');
        expect(await library.archiveFile(record).readAsBytes(), [1, 2]);
      }
    },
  );

  test('persisted package paths cannot escape managed storage', () {
    final json = GamePatchDownloadRecord(
      id: 'fixture',
      resourceId: 'local:fixture',
      source: PatchSource.local,
      name: 'fixture.zip',
      archiveRelativePath: 'downloads/patches/archives/package.zip',
      archiveSha256: sha256.convert([1, 2]).toString(),
      sourceUrl: '',
      bytes: 2,
      downloadedAt: DateTime.utc(2026, 11, 26),
      isConfigurationScript: false,
    ).toJson();
    for (final value in [
      '../package.zip',
      'downloads/patches/archives/../../outside.zip',
      'downloads/patches/archives/.. /outside.zip',
      'downloads/patches/archives/package.zip ',
      r'downloads\patches\archives\package.zip',
      'C:/outside.zip',
      '/downloads/patches/archives/package.zip',
    ]) {
      expect(
        () => GamePatchDownloadRecord.fromJson({
          ...json,
          'archiveRelativePath': value,
        }),
        throwsFormatException,
        reason: value,
      );
    }
    expect(GamePatchDownloadRecord.fromJson(json).appId, isNull);
    expect(GamePatchDownloadRecord.fromJson(json).kind, isNull);
  });

  test(
    'new content from one local resource updates its installation',
    () async {
      final game = await Directory(p.join(temporary.path, 'game')).create();
      final api = File(p.join(game.path, 'api.dll'));
      await api.writeAsString('original');
      final patching = PatchingService(
        paths: paths,
        settings: SettingsStore(paths),
      );
      final target = PatchTarget(
        appId: 123,
        directory: game.path,
        gameVersion: '100',
      );
      final source = File(p.join(temporary.path, 'update.zip'));
      for (final content in ['first', 'second']) {
        final archive = Archive()
          ..addFile(ArchiveFile.string('api.dll', content));
        await source.writeAsBytes(ZipEncoder().encode(archive));
        final record = await library.importArchive(source.path, appId: 123);
        final plan = await patching.prepareArchive(
          target,
          library.archiveFile(record).path,
          downloadId: record.resourceId,
          archiveSha256: record.archiveSha256,
          kind: 'local',
        );
        await patching.executeInstall(plan);
        expect(await api.readAsString(), content);
        expect(await patching.installedPatches(game.path), hasLength(1));
      }
      final installed = (await patching.installedPatches(game.path)).single;
      await patching.executeUninstall(
        await patching.prepareUninstall(target, installed.id),
      );
      expect(await api.readAsString(), 'original');
    },
  );

  test(
    'local packages with the same filename retain distinct resource identities',
    () async {
      final firstDirectory = await Directory(
        p.join(temporary.path, 'one'),
      ).create();
      final secondDirectory = await Directory(
        p.join(temporary.path, 'two'),
      ).create();
      final first = await library.importArchive(
        (await File(
          p.join(firstDirectory.path, 'patch.zip'),
        ).writeAsBytes([1, 2])).path,
      );
      final second = await library.importArchive(
        (await File(
          p.join(secondDirectory.path, 'patch.zip'),
        ).writeAsBytes([3, 4])).path,
      );
      expect(first.resourceId, isNot(second.resourceId));
      expect(await library.downloads.load(), hasLength(2));
      expect(
        await library.downloads.file.readAsString(),
        isNot(contains(temporary.path)),
      );
    },
  );

  test('receiving valid content repairs a damaged managed archive', () async {
    final input = await localFile('repair.zip', [1, 2, 3]);
    final first = await library.importArchive(input.path);
    await library.archiveFile(first).writeAsBytes([9, 9]);
    final repaired = await library.importArchive(input.path);
    expect(repaired.id, first.id);
    expect(await library.archiveFile(repaired).readAsBytes(), [1, 2, 3]);
    expect(await library.downloads.load(), hasLength(1));
  });
}
