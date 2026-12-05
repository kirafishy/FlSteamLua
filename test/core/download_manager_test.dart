import 'dart:io';

import 'package:fl_steam_lua/core/download_manager.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'unlabelled byte downloads retain the caller progress message',
    () async {
      final tasks = TaskCenter();
      addTearDown(tasks.dispose);
      final task = tasks.begin('Fixture download');
      task.reportProgress('正在下载测试文件');
      final client = MockClient(
        (_) async => http.Response.bytes([1, 2, 3], 200),
      );
      addTearDown(client.close);

      final bytes = await DownloadManager(
        client,
      ).bytes(Uri.parse('https://example.test/fixture.bin'), task: task);

      expect(bytes, [1, 2, 3]);
      expect(task.task.message, '正在下载测试文件');
      expect(task.task.progress, 1);
      expect(task.task.logs, isEmpty);
      tasks.complete(task);
    },
  );

  test(
    'download manager owns progress, atomic output and result path',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'fl-download-manager-',
      );
      addTearDown(() => root.delete(recursive: true));
      final target = File('${root.path}/nested/fixture.zip');
      final tasks = TaskCenter();
      addTearDown(tasks.dispose);

      final saved = await tasks.run('Download fixture', (context) async {
        context.report('Starting download');
        final file =
            await DownloadManager(
              MockClient((request) async {
                expect(
                  request.url,
                  Uri.parse('https://example.test/fixture.zip'),
                );
                return http.Response.bytes([1, 2, 3, 4], 200);
              }),
            ).file(
              Uri.parse('https://example.test/fixture.zip'),
              target,
              task: context,
              expectedBytes: 4,
              label: 'Downloading fixture',
            );
        return file;
      });

      expect(await saved.readAsBytes(), [1, 2, 3, 4]);
      expect(await File('${target.path}.part').exists(), isFalse);
      final task = tasks.tasks.single;
      expect(task.status, TaskStatus.succeeded);
      expect(task.progress, 1);
      expect(task.outputPath, target.path);
      expect(task.logs, ['Starting download']);
    },
  );

  test('download manager follows only validated redirects', () async {
    final root = await Directory.systemTemp.createTemp('fl-download-redirect-');
    addTearDown(() => root.delete(recursive: true));
    final target = File('${root.path}/fixture.zip');
    final requested = <Uri>[];
    final manager = DownloadManager(
      MockClient((request) async {
        requested.add(request.url);
        if (request.url.path == '/start') {
          return http.Response(
            '',
            HttpStatus.found,
            headers: const {'location': '/files/fixture.zip'},
          );
        }
        return http.Response.bytes([7, 8, 9], HttpStatus.ok);
      }),
    );
    final redirects = <Uri>[];

    await manager.file(
      Uri.parse('https://example.test/start'),
      target,
      validateRedirect: (_, next) => redirects.add(next),
    );

    expect(redirects, [Uri.parse('https://example.test/files/fixture.zip')]);
    expect(requested, [
      Uri.parse('https://example.test/start'),
      Uri.parse('https://example.test/files/fixture.zip'),
    ]);
    expect(await target.readAsBytes(), [7, 8, 9]);
  });
}
