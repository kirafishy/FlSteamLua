import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/tools/manifest_monitor.dart';
import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

void main() {
  Future<File> createLog(String prefix) async {
    final temp = await Directory.systemTemp.createTemp(prefix);
    addTearDown(() => temp.delete(recursive: true));
    final log = File(p.join(temp.path, 'logs', 'content_log.txt'));
    await log.parent.create();
    await log.writeAsString('');
    return log;
  }

  Future<void> waitForStatus(
    TaskCenter tasks,
    String title,
    TaskStatus status,
  ) {
    final done = Completer<void>();
    void changed() {
      if (tasks.tasks.any(
        (task) => task.title == title && task.status == status,
      )) {
        tasks.removeListener(changed);
        done.complete();
      }
    }

    tasks.addListener(changed);
    changed();
    return done.future;
  }

  test(
    'parses real content log request while preserving 64-bit manifest IDs',
    () {
      final request = ManifestRequest.parse(
        'BYldRequestDepotManifest(App: 50, Depot: 71, Manifest: 99900011122233344, token: 0)',
      );
      expect(request?.appId, 50);
      expect(request?.depotId, 71);
      expect(request?.manifestId, '99900011122233344');
      expect(ManifestRequest.parse('ordinary log message'), isNull);
    },
  );

  test('rejects HTML and accepts zipped manifest magic', () {
    expect(
      () => ManifestCdnDownloader.unwrapManifest('<html>oops</html>'.codeUnits),
      throwsFormatException,
    );
    final manifest = [0xd0, 0x17, 0xf6, 0x71, ...List.filled(40, 0)];
    final zip = ZipEncoder().encode(
      Archive()..addFile(ArchiveFile('z', manifest.length, manifest)),
    );
    expect(ManifestCdnDownloader.unwrapManifest(zip), manifest);
  });

  test(
    'CDN repair writes only verified manifests to fixture Steam directory',
    () async {
      final temp = await Directory.systemTemp.createTemp('flsteam-monitor-');
      addTearDown(() => temp.delete(recursive: true));
      final bytes = [0xd0, 0x17, 0xf6, 0x71, ...List.filled(40, 0)];
      final downloader = ManifestCdnDownloader(
        localizations: () => localizationsFor('en'),
        resolveCode: ({required appId, required depotId, required gid}) async {
          expect((appId, depotId, gid), (50, 71, '99900011122233344'));
          return '123456';
        },
        cdnHost: 'cdn.test',
        client: MockClient((request) async {
          expect(
            request.url.path,
            '/depot/71/manifest/99900011122233344/5/123456',
          );
          return http.Response.bytes(bytes, 200);
        }),
      );
      addTearDown(downloader.dispose);
      final tasks = TaskCenter();
      final file = await tasks.run(
        'fixture',
        (task) => downloader.download(
          temp.path,
          const ManifestRequest(50, 71, '99900011122233344'),
          task,
        ),
      );
      expect(await file.readAsBytes(), bytes);
      expect(p.basename(file.path), '71_99900011122233344.manifest');
      expect(tasks.tasks.single.status, TaskStatus.succeeded);
    },
  );

  test(
    'monitor localizes task titles and CDN progress using its supplied locale',
    () async {
      final log = await createLog('flsteam-monitor-localized-');
      final tasks = TaskCenter();
      addTearDown(tasks.dispose);
      final messages = <String>{};
      tasks.addListener(() {
        for (final task in tasks.tasks) {
          messages.add(task.message);
        }
      });
      final downloader = ManifestCdnDownloader(
        localizations: () => localizationsFor('zh'),
        resolveCode: ({required appId, required depotId, required gid}) async =>
            '123456',
        cdnHost: 'cdn.test',
        client: MockClient(
          (_) async => http.Response.bytes([
            0xd0,
            0x17,
            0xf6,
            0x71,
            ...List.filled(40, 0),
          ], 200),
        ),
      );
      addTearDown(downloader.dispose);
      final monitor = ManifestMonitor(
        localizations: () => localizationsFor('zh'),
        tasks: tasks,
        interval: const Duration(days: 1),
        download: (request, task) async {
          await downloader.download(log.parent.parent.path, request, task);
        },
      );
      addTearDown(monitor.dispose);
      await monitor.start(log.parent.parent.path);
      await log.writeAsString(
        'BYldRequestDepotManifest(App: 50, Depot: 71, Manifest: 200)\n',
        mode: FileMode.append,
      );
      final completed = waitForStatus(tasks, '清单 71', TaskStatus.succeeded);

      await monitor.poll();
      await completed;

      expect(tasks.tasks.single.title, '清单 71');
      expect(messages, contains('正在解析清单请求码'));
      expect(messages, contains('正在从 cdn.test 下载清单'));
      expect(messages, isNot(contains('Resolving manifest request code')));
      expect(messages, isNot(contains('Downloading manifest from cdn.test')));
    },
  );

  test(
    'monitor ignores old and duplicate requests and handles appended lines',
    () async {
      final temp = await Directory.systemTemp.createTemp('flsteam-tail-');
      addTearDown(() => temp.delete(recursive: true));
      final log = File(p.join(temp.path, 'logs', 'content_log.txt'));
      await log.parent.create();
      await log.writeAsString(
        'BYldRequestDepotManifest(App: 50, Depot: 70, Manifest: 100)\n',
      );
      final requests = <ManifestRequest>[];
      final monitor = ManifestMonitor(
        localizations: () => localizationsFor('en'),
        tasks: TaskCenter(),
        interval: const Duration(days: 1),
        pacing: Duration.zero,
        download: (request, task) async {
          requests.add(request);
        },
      );
      addTearDown(monitor.dispose);
      await monitor.start(temp.path);
      await log.writeAsString(
        'BYldRequestDepotManifest(App: 50, Depot: 71, Manifest: 200)\n'
        'BYldRequestDepotManifest(App: 50, Depot: 71, Manifest: 200)\n',
        mode: FileMode.append,
      );
      await monitor.poll();
      await Future<void>.delayed(Duration.zero);
      expect(requests.map((r) => r.depotId), [71]);
      monitor.stop();
      expect(monitor.isRunning, false);
    },
  );

  test(
    'stop cancels only its download and a restart drains the new queue',
    () async {
      final log = await createLog('flsteam-monitor-restart-');
      final tasks = TaskCenter();
      addTearDown(tasks.dispose);
      final unrelated = tasks.begin('Unrelated download');
      final started = Completer<TaskContext>();
      final release = Completer<void>();
      final requests = <int>[];
      final monitor = ManifestMonitor(
        localizations: () => localizationsFor('en'),
        tasks: tasks,
        interval: const Duration(days: 1),
        pacing: Duration.zero,
        download: (request, task) async {
          requests.add(request.depotId);
          if (request.depotId == 71) {
            started.complete(task);
            await release.future;
          }
        },
      );
      addTearDown(monitor.dispose);
      await monitor.start(log.parent.parent.path);
      await log.writeAsString(
        'BYldRequestDepotManifest(App: 50, Depot: 71, Manifest: 200)\n'
        'BYldRequestDepotManifest(App: 50, Depot: 73, Manifest: 400)\n',
        mode: FileMode.append,
      );
      await monitor.poll();
      final oldTask = await started.future;

      monitor.stop();
      expect(oldTask.isCancelled, isTrue);
      expect(unrelated.isCancelled, isFalse);
      await monitor.start(log.parent.parent.path);
      await log.writeAsString(
        'BYldRequestDepotManifest(App: 50, Depot: 72, Manifest: 300)\n',
        mode: FileMode.append,
      );
      await monitor.poll();
      expect(requests, [71]);

      final restarted = waitForStatus(
        tasks,
        'Manifest 72',
        TaskStatus.succeeded,
      );
      release.complete();
      await restarted;
      expect(oldTask.task.status, TaskStatus.cancelled);
      expect(requests, [71, 72]);
      expect(
        monitor.logs.any((line) => line.contains('Saved 71_200')),
        isFalse,
      );
      expect(unrelated.task.status, TaskStatus.running);
      expect(unrelated.isCancelled, isFalse);
    },
  );

  test(
    'dispose cancels its in-flight task without cancelling other work',
    () async {
      final log = await createLog('flsteam-monitor-dispose-');
      final tasks = TaskCenter();
      addTearDown(tasks.dispose);
      final unrelated = tasks.begin('Unrelated download');
      final started = Completer<TaskContext>();
      final release = Completer<void>();
      final monitor = ManifestMonitor(
        localizations: () => localizationsFor('en'),
        tasks: tasks,
        interval: const Duration(days: 1),
        download: (request, task) async {
          started.complete(task);
          await release.future;
        },
      );
      await monitor.start(log.parent.parent.path);
      await log.writeAsString(
        'BYldRequestDepotManifest(App: 50, Depot: 71, Manifest: 200)\n',
        mode: FileMode.append,
      );
      await monitor.poll();
      final task = await started.future;

      monitor.dispose();
      expect(task.isCancelled, isTrue);
      expect(unrelated.isCancelled, isFalse);
      final cancelled = waitForStatus(
        tasks,
        'Manifest 71',
        TaskStatus.cancelled,
      );
      release.complete();
      await cancelled;
      expect(unrelated.task.status, TaskStatus.running);
    },
  );

  test(
    'poll interrupted by stop cannot enqueue old lines after restart',
    () async {
      final log = await createLog('flsteam-monitor-poll-');
      final tasks = TaskCenter();
      addTearDown(tasks.dispose);
      final requests = <int>[];
      final monitor = ManifestMonitor(
        localizations: () => localizationsFor('en'),
        tasks: tasks,
        interval: const Duration(days: 1),
        pacing: Duration.zero,
        download: (request, task) async => requests.add(request.depotId),
      );
      addTearDown(monitor.dispose);
      await monitor.start(log.parent.parent.path);
      await log.writeAsString(
        'BYldRequestDepotManifest(App: 50, Depot: 71, Manifest: 200)\n',
        mode: FileMode.append,
      );

      final oldPoll = monitor.poll();
      monitor.stop();
      await monitor.start(log.parent.parent.path);
      await oldPoll;
      expect(requests, isEmpty);
      await log.writeAsString(
        'BYldRequestDepotManifest(App: 50, Depot: 72, Manifest: 300)\n',
        mode: FileMode.append,
      );
      final downloaded = waitForStatus(
        tasks,
        'Manifest 72',
        TaskStatus.succeeded,
      );
      await monitor.poll();
      await downloaded;
      expect(requests, [72]);
      expect(monitor.isRunning, isTrue);
    },
  );
}
