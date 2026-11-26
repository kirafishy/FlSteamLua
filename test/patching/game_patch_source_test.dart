import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/patching/game_patch_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('VM table separates patches from game configuration scripts', () {
    final table = GamePatchSourceService.parseVmText('''
123-2626638: https://example.test/vm.zip
123-V38: https://example.test/v38.zip
123-fix: https://example.test/fix.zip
123-crack: https://example.test/crack.zip
VBS: https://example.test/vbs.zip
VNS: https://example.test/vns.zip
456-fix: https://example.test/other.zip
not a patch line
''');
    final app = table.catalogForApp(123);
    expect(app.patches.map((option) => option.kind), [
      GamePatchKind.vm,
      GamePatchKind.v38,
      GamePatchKind.fix,
      GamePatchKind.crack,
    ]);
    expect(app.patches.first.buildId, '2626638');
    expect(app.configurationScripts.map((script) => script.kind), [
      GamePatchKind.vbs,
      GamePatchKind.vns,
    ]);

    final noVirtualMachine = table.catalogForApp(456);
    expect(noVirtualMachine.patches.map((option) => option.kind), [
      GamePatchKind.fix,
    ]);
    expect(noVirtualMachine.configurationScripts.map((script) => script.kind), [
      GamePatchKind.vns,
    ]);
  });

  test(
    'source manifests are attached only when the AppID is present',
    () async {
      final temporary = await Directory.systemTemp.createTemp(
        'flsteam-patch-catalog-',
      );
      final client = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('VM.txt')) {
          return http.Response(
            '123-2626638: https://example.test/vm.zip\n'
            '123-V38: https://example.test/v38.zip\n',
            200,
          );
        }
        if (path.endsWith('manifest_VM.json')) {
          return http.Response(
            jsonEncode({
              '123': ['4567_123456789'],
            }),
            200,
          );
        }
        if (path.endsWith('manifest_ids.json')) {
          return http.Response(
            jsonEncode({
              '123': ['4568_987654321'],
              '999': ['1_2'],
            }),
            200,
          );
        }
        return http.Response('', 404);
      });
      final service = GamePatchSourceService(
        paths: AppPaths(temporary.path),
        client: client,
      );
      try {
        final catalog = await service.loadCatalog(123);
        expect(
          catalog.patches
              .firstWhere((option) => option.kind == GamePatchKind.vm)
              .manifestIds,
          {4567: '123456789'},
        );
        expect(
          catalog.patches
              .firstWhere((option) => option.kind == GamePatchKind.v38)
              .manifestIds,
          {4568: '987654321'},
        );
      } finally {
        service.close();
        await temporary.delete(recursive: true);
      }
    },
  );

  test('download keeps the archive without extracting it', () async {
    final temporary = await Directory.systemTemp.createTemp(
      'flsteam-patch-source-',
    );
    final paths = AppPaths(temporary.path);
    final archive = Archive()
      ..addFile(ArchiveFile('readme.txt', 8, utf8.encode('fixture!')));
    final archiveBytes = ZipEncoder().encode(archive);
    final client = MockClient(
      (request) async => http.Response.bytes(
        archiveBytes,
        200,
        headers: const {'content-type': 'application/zip'},
      ),
    );
    final service = GamePatchSourceService(paths: paths, client: client);
    try {
      final result = await service.downloadArchive(
        123,
        GamePatchOption(
          kind: GamePatchKind.vm,
          buildId: '2626638',
          url: Uri.parse('https://example.test/patch.zip'),
        ),
      );
      final saved = File(result.archivePath);
      expect(await saved.exists(), isTrue);
      expect(await saved.readAsBytes(), archiveBytes);
      expect(
        Directory(
          '${saved.parent.path}${Platform.pathSeparator}123-vm-2626638',
        ).existsSync(),
        isFalse,
      );
      expect(result.bytes, archiveBytes.length);
      expect(result.sha256Digest, hasLength(64));
    } finally {
      service.close();
      await temporary.delete(recursive: true);
    }
  });

  test(
    'changed downloads retain both content versions for the same resource',
    () async {
      final temporary = await Directory.systemTemp.createTemp(
        'flsteam-patch-versions-',
      );
      var revision = 0;
      final service = GamePatchSourceService(
        paths: AppPaths(temporary.path),
        client: MockClient(
          (request) async => http.Response.bytes([++revision], 200),
        ),
      );
      final option = GamePatchOption(
        kind: GamePatchKind.fix,
        url: Uri.parse('https://example.test/fix.zip'),
      );
      try {
        final first = await service.downloadArchive(123, option);
        final second = await service.downloadArchive(123, option);
        expect(first.archivePath, isNot(second.archivePath));
        expect(await File(first.archivePath).readAsBytes(), [1]);
        expect(await File(second.archivePath).readAsBytes(), [2]);
      } finally {
        service.close();
        await temporary.delete(recursive: true);
      }
    },
  );

  test(
    'parallel downloads of one resource use separate partial files',
    () async {
      final temporary = await Directory.systemTemp.createTemp(
        'flsteam-patch-parallel-',
      );
      final service = GamePatchSourceService(
        paths: AppPaths(temporary.path),
        client: MockClient(
          (request) async => http.Response.bytes([1, 2, 3], 200),
        ),
      );
      final option = GamePatchOption(
        kind: GamePatchKind.fix,
        url: Uri.parse('https://example.test/fix.zip'),
      );
      try {
        final results = await Future.wait([
          for (var index = 0; index < 4; index++)
            service.downloadArchive(123, option),
        ]);
        expect(
          results.map((result) => result.sha256Digest).toSet(),
          hasLength(1),
        );
        for (final result in results) {
          expect(await File(result.archivePath).readAsBytes(), [1, 2, 3]);
        }
      } finally {
        service.close();
        await temporary.delete(recursive: true);
      }
    },
  );

  test(
    'download progress stays in the unified task without log spam',
    () async {
      final temporary = await Directory.systemTemp.createTemp(
        'flsteam-patch-progress-',
      );
      final archive = Archive()
        ..addFile(ArchiveFile('readme.txt', 8, utf8.encode('fixture!')));
      final client = MockClient(
        (request) async => http.Response.bytes(
          ZipEncoder().encode(archive),
          200,
          headers: const {'content-type': 'application/zip'},
        ),
      );
      final service = GamePatchSourceService(
        paths: AppPaths(temporary.path),
        client: client,
      );
      final tasks = TaskCenter();
      try {
        await tasks.run(
          'Download patch',
          (context) => service.downloadArchive(
            123,
            GamePatchOption(
              kind: GamePatchKind.vm,
              buildId: '2626638',
              url: Uri.parse('https://example.test/patch.zip'),
            ),
            context: context,
          ),
        );
        final task = tasks.tasks.single;
        expect(task.message, 'Patch archive downloaded');
        expect(task.progress, 1);
        expect(task.logs, isEmpty);
        expect(task.outputPath, endsWith('.zip'));
      } finally {
        tasks.dispose();
        service.close();
        await temporary.delete(recursive: true);
      }
    },
  );
}
