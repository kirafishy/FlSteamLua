import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/features/patching/game_patch_source.dart';
import 'package:fl_steam_lua/features/patching/patch_download_store.dart';
import 'package:fl_steam_lua/features/patching/patch_library.dart';
import 'package:fl_steam_lua/features/tools/online/online_services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temporary;
  late AppPaths paths;
  late GamePatchDownloadStore store;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('flsteam-patch-store-');
    paths = AppPaths(p.join(temporary.path, 'app'));
    store = GamePatchDownloadStore(paths);
    await store.file.parent.create(recursive: true);
  });

  tearDown(() => temporary.delete(recursive: true));

  Map<String, Object?> versionOneRecord({String? archivePath}) => {
    'id': '123:v38:V38',
    'appId': 123,
    'kind': 'v38',
    'suffix': 'V38',
    'buildId': '100',
    'archivePath': archivePath ?? paths.file('downloads/patches/123/V38.zip'),
    'archiveSha256': sha256.convert([1, 2]).toString(),
    'sourceUrl': 'https://patch.test/V38.zip',
    'bytes': 2,
    'downloadedAt': '2026-11-26T00:00:00.000Z',
    'isConfigurationScript': false,
  };

  Future<void> saveVersionOne(Map<String, Object?> record) =>
      store.file.writeAsString(
        jsonEncode({
          'version': 1,
          'records': [record],
        }),
      );

  test(
    'loads the existing version-one catalog inventory without rewriting it',
    () async {
      final record = versionOneRecord();
      final archive = File(record['archivePath']! as String);
      await archive.parent.create(recursive: true);
      await archive.writeAsBytes([1, 2]);
      await saveVersionOne(record);
      final originalInventory = await store.file.readAsBytes();

      final loaded = (await store.load()).single;

      expect(loaded.source, PatchSource.catalog);
      expect(loaded.name, 'V38.zip');
      expect(loaded.appId, 123);
      expect(loaded.buildId, '100');
      expect(loaded.archiveRelativePath, 'downloads/patches/123/V38.zip');
      expect(
        loaded.resourceId,
        sha256
            .convert(utf8.encode(jsonEncode(['catalog', '123:v38:V38'])))
            .toString(),
      );
      expect(
        loaded.id,
        sha256
            .convert(
              utf8.encode(
                jsonEncode(['catalog', '123:v38:V38', record['archiveSha256']]),
              ),
            )
            .toString(),
      );
      expect(await store.file.readAsBytes(), originalInventory);
      expect(await archive.readAsBytes(), [1, 2]);
    },
  );

  test(
    'keeps an absent version-one archive manageable and saves on user action',
    () async {
      await saveVersionOne(versionOneRecord());
      final loaded = (await store.load()).single;

      await store.bind(loaded.id, 456);

      final saved =
          jsonDecode(await store.file.readAsString()) as Map<String, dynamic>;
      expect(saved['version'], 2);
      expect((await store.load()).single.appId, 456);
      expect(
        (await store.load()).single.archiveRelativePath,
        'downloads/patches/123/V38.zip',
      );
      expect(saved['records'].single, isNot(contains('archivePath')));
    },
  );

  test('reads version-one paths inside a configured base location', () async {
    await Directory(paths.root).rename(p.join(temporary.path, 'managed-data'));
    paths.configureBasePath(p.join(temporary.path, 'managed-data'));
    await saveVersionOne(versionOneRecord());

    expect(
      (await store.load()).single.archiveRelativePath,
      'downloads/patches/123/V38.zip',
    );
  });

  test(
    'rejects version-one archive paths outside its managed game directory',
    () async {
      for (final archive in [
        p.join(temporary.path, 'external.zip'),
        paths.file('downloads/patches/456/V38.zip'),
        paths.file('downloads/patches/123/nested/V38.zip'),
        paths.file('downloads/patches/123/V38.zip '),
      ]) {
        await saveVersionOne(versionOneRecord(archivePath: archive));
        await expectLater(store.load(), throwsFormatException, reason: archive);
      }
    },
  );

  test(
    'continues to reject unknown schemas and damaged version-two records',
    () async {
      for (final inventory in [
        {'version': 3, 'records': <Object?>[]},
        {
          'version': 2,
          'records': [versionOneRecord()],
        },
        {
          'version': 1,
          'records': [17],
        },
      ]) {
        await store.file.writeAsString(jsonEncode(inventory));
        await expectLater(store.load(), throwsFormatException);
      }
    },
  );

  test(
    'a repeated catalog download keeps the version-one resource identity',
    () async {
      final oldRecord = versionOneRecord();
      final oldArchive = File(oldRecord['archivePath']! as String);
      await oldArchive.parent.create(recursive: true);
      await oldArchive.writeAsBytes([1, 2]);
      await saveVersionOne(oldRecord);
      final old = (await store.load()).single;
      var payload = [1, 2];
      final catalog = GamePatchSourceService(
        paths: paths,
        client: MockClient((_) async => http.Response.bytes(payload, 200)),
      );
      final onlineFix = OnlineFixService(paths: paths);
      final library = PatchLibrary(
        paths: paths,
        onlineFix: onlineFix,
        catalog: catalog,
      );
      try {
        final option = GamePatchOption(
          kind: GamePatchKind.v38,
          url: Uri.parse('https://patch.test/V38.zip'),
        );
        final repeated = await library.downloadPatch(123, option);
        expect(repeated.id, old.id);
        expect(repeated.resourceId, old.resourceId);
        expect(await store.load(), hasLength(1));

        payload = [3, 4];
        final updated = await library.downloadPatch(123, option);
        expect(updated.id, isNot(old.id));
        expect(updated.resourceId, old.resourceId);
        expect(await store.load(), hasLength(2));
        expect(await oldArchive.readAsBytes(), [1, 2]);
      } finally {
        library.dispose();
        onlineFix.dispose();
      }
    },
  );

  test(
    'version-one scripts use the current script resource identity',
    () async {
      await saveVersionOne({
        ...versionOneRecord(),
        'id': '123:vbs:VBS',
        'kind': 'vbs',
        'suffix': 'VBS',
        'isConfigurationScript': true,
      });

      final script = (await store.load()).single;

      expect(script.isConfigurationScript, isTrue);
      expect(
        script.resourceId,
        sha256
            .convert(utf8.encode(jsonEncode(['catalog', '123:vbs'])))
            .toString(),
      );
    },
  );
}
