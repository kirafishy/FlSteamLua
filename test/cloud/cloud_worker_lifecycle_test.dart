import 'dart:io';

import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_worker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart';

void main() {
  late Directory configuration;
  late CloudWorker worker;

  setUp(() async {
    configuration = await Directory.systemTemp.createTemp(
      'cloud 配置 directory ',
    );
    final fixture = p.join(
      p.current,
      'build',
      'cloud760_tool',
      'Release',
      'cloud_sleep_helper.exe',
    );
    expect(
      await File(fixture).exists(),
      isTrue,
      reason:
          'Run python scripts/test-cloud760-native.py before this native test.',
    );
    worker = CloudWorker(
      executable: fixture,
      configurationDirectory: configuration.path,
    );
  });

  tearDown(() async {
    await worker.close();
    await configuration.delete(recursive: true);
  });

  Future<Map<String, dynamic>> sync(String library) => worker.sync(
    library: library,
    provider: 'folder',
    accountId: '123',
    appId: 440,
    cloudRoot: p.join(configuration.path, 'cloud root'),
  );

  test(
    'single-game pull receives isolated configuration and validates its receipt',
    () async {
      final result = await sync('fixture-valid');
      expect(result['local_cn'], 2);
      expect(result['local_file_count'], 1);
      expect(result['had_newer'], true);
      expect(
        await File(p.join(configuration.path, 'started.pid')).exists(),
        isTrue,
      );
      await expectLater(sync('fixture-invalid'), throwsFormatException);
    },
    skip: !Platform.isWindows,
  );

  test(
    'plugin invalidation leaves app management running until app shutdown',
    () async {
      final operation = worker.steam760(
        steamPath: configuration.path,
        request: {'operation': 'list'},
      );
      final cancelled = expectLater(operation, throwsA(isA<TaskCancelled>()));
      final trace = File(p.join(configuration.path, 'started.pid'));
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (!await trace.exists() && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(await trace.exists(), isTrue);
      final handle = OpenProcess(
        SYNCHRONIZE,
        FALSE,
        int.parse(await trace.readAsString()),
      );
      expect(handle, isNot(0));
      try {
        worker.cancelPluginSession();
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(WaitForSingleObject(handle, 0), WAIT_TIMEOUT);
        await worker.close();
        await cancelled;
        expect(WaitForSingleObject(handle, 0), WAIT_OBJECT_0);
      } finally {
        CloseHandle(handle);
      }
    },
    skip: !Platform.isWindows,
  );

  test(
    'closing the application reclaims a running pull without task context',
    () async {
      final operation = sync('fixture-hold');
      final cancelled = expectLater(operation, throwsA(isA<TaskCancelled>()));
      final trace = File(p.join(configuration.path, 'started.pid'));
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (!await trace.exists() && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(
        await trace.exists(),
        isTrue,
        reason: 'The pull fixture never started.',
      );
      final pid = int.parse(await trace.readAsString());
      final handle = OpenProcess(SYNCHRONIZE, FALSE, pid);
      expect(handle, isNot(0));
      try {
        expect(WaitForSingleObject(handle, 0), WAIT_TIMEOUT);
        await worker.close();
        await cancelled;
        expect(
          WaitForSingleObject(handle, 0),
          WAIT_OBJECT_0,
          reason: 'The pull process survived close.',
        );
      } finally {
        CloseHandle(handle);
      }
    },
    skip: !Platform.isWindows,
  );
}
