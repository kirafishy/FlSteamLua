import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/logs/app_log_service.dart';
import 'package:fl_steam_lua/features/logs/log_entry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  late AppPaths paths;
  late AppLogService logs;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('fl-app-logs-');
    paths = AppPaths('${root.path}/app');
    logs = AppLogService(paths: paths);
  });

  tearDown(() async {
    await logs.close();
    logs.dispose();
    await root.delete(recursive: true);
  });

  test(
    'restores history then appends buffered startup and live entries',
    () async {
      final file = File(paths.file('logs/application.jsonl'));
      await file.parent.create(recursive: true);
      await file.writeAsString(
        '${jsonEncode({'version': 1, 'time': '2026-11-29T08:00:00Z', 'level': 'warning', 'module': 'startup', 'message': 'Previous real event'})}\n',
      );
      logs.record(LogLevel.info, 'startup', 'Current startup');
      await logs.initialize();
      logs.record(
        LogLevel.error,
        'test',
        'Current failure',
        stack: StackTrace.fromString('#0 fixture.dart:12'),
      );
      await logs.flush();
      expect(logs.entries.map((entry) => entry.message), [
        'Previous real event',
        'Current startup',
        'Current failure\n#0 fixture.dart:12',
      ]);
      expect(logs.entries.first.time, '2026-11-29T08:00:00Z');
      expect(await file.readAsLines(), hasLength(3));
      await logs.close();
      logs.dispose();
      logs = AppLogService(paths: paths);
      await logs.initialize();
      expect(logs.entries, hasLength(3));
      expect(logs.entries.last.level, LogLevel.error);
      expect(logs.persistenceError, isNull);
    },
  );

  test(
    'invalid persisted lines do not invent records or discard valid lines',
    () async {
      final file = File(paths.file('logs/application.jsonl'));
      await file.parent.create(recursive: true);
      await file.writeAsString(
        '${jsonEncode({'version': 1, 'time': '09:41:02', 'level': 'future-level', 'module': 'test', 'message': 'Real entry'})}\n{"version":1',
      );
      await logs.initialize();
      expect(logs.entries, hasLength(1));
      expect(logs.entries.single.time, '09:41:02');
      expect(logs.entries.single.level, LogLevel.unknown);
      logs.record(LogLevel.info, 'test', 'After truncated write');
      await logs.flush();
      await logs.close();
      logs.dispose();
      logs = AppLogService(paths: paths);
      await logs.initialize();
      expect(logs.entries.map((entry) => entry.message), [
        'Real entry',
        'After truncated write',
      ]);
    },
  );

  test('task subscription emits each real transition and log once', () async {
    final tasks = TaskCenter();
    addTearDown(tasks.dispose);
    await logs.initialize();
    logs.attachTasks(tasks);
    final task = tasks.begin('Import game', appId: 10);
    task.log('Reading archive');
    task.reportProgress('Reading archive', .5);
    task.reportProgress('Reading archive', .75);
    task.log('Writing Lua');
    tasks.complete(task);
    tasks.clearCompleted();
    final second = tasks.begin('Second import');
    tasks.fail(
      second,
      ProcessException(
        'secret-executable',
        ['--token', 'secret-argument'],
        'Process failed',
        7,
      ),
    );
    await logs.flush();
    expect(logs.entries.map((entry) => entry.message), [
      'Import game: started',
      'Reading archive',
      'Writing Lua',
      'Import game: succeeded',
      'Second import: started',
      'Second import: failed\nProcessException: Process failed',
    ]);
    expect(logs.entries.last.level, LogLevel.error);
    final text = await File(
      paths.file('logs/application.jsonl'),
    ).readAsString();
    expect(text, isNot(contains('secret-argument')));
    expect(text, isNot(contains('secret-executable')));
  });

  test(
    'attaching does not replay tasks completed before logging began',
    () async {
      final tasks = TaskCenter();
      addTearDown(tasks.dispose);
      final old = tasks.begin('Old task');
      old.log('Old detail');
      tasks.complete(old);
      logs.attachTasks(tasks);
      await logs.initialize();
      expect(logs.entries, isEmpty);
      final fresh = tasks.begin('New task');
      tasks.cancelManual(fresh);
      await logs.flush();
      expect(logs.entries.map((entry) => entry.message), [
        'New task: started',
        'New task: cancelled',
      ]);
    },
  );

  test(
    'rotates at four MiB and keeps current plus one previous file',
    () async {
      final file = File(paths.file('logs/application.jsonl'));
      final previous = File(paths.file('logs/application.previous.jsonl'));
      await file.parent.create(recursive: true);
      await previous.writeAsString('obsolete archive\n');
      final filled = jsonEncode({
        'version': 1,
        'time': '2026-11-29T08:00:00Z',
        'level': 'info',
        'module': 'fixture',
        'message': 'x' * (AppLogService.maxFileBytes - 140),
      });
      await file.writeAsString('$filled\n');
      await logs.initialize();
      logs.record(LogLevel.info, 'rotation', 'Next event forces rotation');
      await logs.flush();
      expect(await previous.readAsString(), '$filled\n');
      expect(await file.length(), lessThan(AppLogService.maxFileBytes));
      expect(await file.readAsString(), contains('Next event forces rotation'));
      expect(await file.parent.list().length, 2);
      expect(logs.persistenceError, isNull);
      await logs.close();
      logs.dispose();
      logs = AppLogService(paths: paths);
      await logs.initialize();
      expect(logs.entries, hasLength(2));
      expect(logs.entries.last.message, 'Next event forces rotation');
    },
  );

  test('bounds startup history without creating synthetic events', () {
    for (var i = 0; i < AppLogService.maxEntries + 3; i++) {
      logs.record(LogLevel.debug, 'fixture', 'Event $i');
    }
    expect(logs.entries, hasLength(AppLogService.maxEntries));
    expect(logs.entries.first.message, 'Event 3');
    expect(logs.entries.last.message, 'Event 2002');
  });

  test(
    'capture can be disabled and re-enabled without losing visible history',
    () async {
      await logs.initialize();
      logs.record(LogLevel.info, 'fixture', 'before toggle');
      await logs.flush();
      logs.setCaptureEnabled(false);
      logs.record(LogLevel.info, 'fixture', 'while disabled');
      await logs.flush();
      expect(logs.entries.map((entry) => entry.message), ['before toggle']);
      expect(
        await File(paths.file('logs/application.jsonl')).readAsString(),
        contains('before toggle'),
      );
      expect(
        await File(paths.file('logs/application.jsonl')).readAsString(),
        isNot(contains('while disabled')),
      );
      logs.setCaptureEnabled(true);
      logs.record(LogLevel.info, 'fixture', 'after toggle');
      await logs.flush();
      expect(logs.entries.map((entry) => entry.message), [
        'before toggle',
        'after toggle',
      ]);
      expect(
        await File(paths.file('logs/application.jsonl')).readAsString(),
        contains('after toggle'),
      );
    },
  );

  test(
    'flush persists an early startup failure before initialization',
    () async {
      logs.record(LogLevel.error, 'startup', 'Storage setup failed');
      await logs.flush();
      final file = File(paths.file('logs/application.jsonl'));
      expect(await file.readAsString(), contains('Storage setup failed'));
      expect(logs.persistenceError, isNull);
    },
  );

  test('reopen sends queued events to a moved log directory once', () async {
    await logs.initialize();
    logs.record(LogLevel.info, 'test', 'Already persisted');
    await logs.flush();
    final oldDirectory = Directory(paths.root);
    final destination = '${root.path}/moved-data';
    await oldDirectory.rename(destination);
    paths.configureBasePath(destination);
    logs.record(LogLevel.info, 'test', 'Queued during move');
    final reopened = logs.reopen();
    logs.record(LogLevel.info, 'test', 'Recorded while reopening');
    await reopened;
    logs.record(LogLevel.info, 'test', 'Recorded after reopening');
    await logs.flush();
    final lines = await File(
      paths.file('logs/application.jsonl'),
    ).readAsLines();
    expect(lines.map((line) => (jsonDecode(line) as Map)['message']), [
      'Already persisted',
      'Queued during move',
      'Recorded while reopening',
      'Recorded after reopening',
    ]);
    expect(await oldDirectory.exists(), isFalse);
    expect(
      logs.entries.map((entry) => entry.filePath),
      everyElement(paths.file('logs/application.jsonl')),
    );
    expect(logs.persistenceError, isNull);
  });

  test('paused storage buffers logs until the base path is rebound', () async {
    await logs.initialize();
    logs.record(LogLevel.info, 'fixture', 'Before move');
    await logs.pauseForStorageMove();
    logs.record(LogLevel.info, 'fixture', 'During move');
    final original = Directory(paths.root);
    final moved = '${root.path}/moved-storage';
    await original.rename(moved);
    paths.configureBasePath(moved);
    await logs.reopen();
    logs.record(LogLevel.info, 'fixture', 'After move');
    await logs.flush();
    final messages = (await File(
      paths.file('logs/application.jsonl'),
    ).readAsLines()).map((line) => (jsonDecode(line) as Map)['message']);
    expect(messages, ['Before move', 'During move', 'After move']);
    expect(await original.exists(), isFalse);
  });

  test(
    'reopen does not copy memory history into an empty new directory',
    () async {
      await logs.initialize();
      logs.record(LogLevel.info, 'test', 'Old directory event');
      await logs.flush();
      paths.configureBasePath('${root.path}/new-data');
      await logs.reopen();
      logs.record(LogLevel.info, 'test', 'New directory event');
      await logs.flush();
      final lines = await File(
        paths.file('logs/application.jsonl'),
      ).readAsLines();
      expect(lines, hasLength(1));
      expect(
        (jsonDecode(lines.single) as Map)['message'],
        'New directory event',
      );
    },
  );

  test('malformed UTF-8 tail does not disable later writes', () async {
    final file = File(paths.file('logs/application.jsonl'));
    await file.parent.create(recursive: true);
    await file.writeAsBytes([
      ...utf8.encode(
        '${jsonEncode({'version': 1, 'time': '2026-11-29T08:00:00Z', 'level': 'info', 'module': 'test', 'message': 'Saved before interruption'})}\n',
      ),
      0xe4,
      0xb8,
    ]);
    await logs.initialize();
    logs.record(LogLevel.info, 'test', 'Recovered logging');
    await logs.flush();
    expect(logs.entries.map((entry) => entry.message), [
      'Saved before interruption',
      'Recovered logging',
    ]);
    expect(logs.persistenceError, isNull);
  });

  test(
    'removes credentials before persistence and keeps useful stack lines',
    () async {
      await logs.initialize();
      logs.record(
        LogLevel.error,
        'network',
        'password=hunter2 access_token="token-value" deviceSecret=device-secret '
            'Bearer bearer-secret https://user:pass@example.test/api?ticket=query-secret#fragment '
            'https://cdn.test/depot/10/manifest/20/5/request-secret '
            'ProcessException: failure\n  Command: native --password process-secret\n'
            'Cookie: session=private-cookie; auth=other-cookie\n'
            'Authorization: Basic private-basic',
        stack: StackTrace.fromString('#0 fixture.dart:42'),
      );
      await logs.flush();
      expect(logs.entries.last.message, contains('#0 fixture.dart:42'));
      final text = await File(
        paths.file('logs/application.jsonl'),
      ).readAsString();
      for (final secret in [
        'hunter2',
        'token-value',
        'device-secret',
        'bearer-secret',
        'user:pass',
        'query-secret',
        'request-secret',
        'process-secret',
        'private-cookie',
        'other-cookie',
        'private-basic',
      ]) {
        expect(text, isNot(contains(secret)), reason: secret);
      }
      expect(text, contains('https://example.test/api'));
    },
  );

  test(
    'persistence failure is exposed while in-memory logging remains usable',
    () async {
      await Directory(paths.root).create(recursive: true);
      await File(paths.file('logs')).writeAsString('blocks directory');
      logs.record(LogLevel.info, 'startup', 'Actual startup');
      await logs.initialize();
      expect(logs.persistenceError, isA<FileSystemException>());
      await File(paths.file('logs')).delete();
      logs.record(LogLevel.warning, 'startup', 'Still available in memory');
      await logs.flush();
      expect(await Directory(paths.file('logs')).exists(), isFalse);
      expect(logs.entries.map((entry) => entry.message), [
        'Actual startup',
        'Still available in memory',
      ]);
    },
  );

  test('failed append preserves visible events and completes flush', () async {
    await logs.initialize();
    final file = File(paths.file('logs/application.jsonl'));
    await Directory(file.path).create();
    logs.record(LogLevel.error, 'disk', 'An actual operation failed');
    await logs.flush();
    expect(logs.persistenceError, isA<FileSystemException>());
    expect(logs.entries.single.message, 'An actual operation failed');
  });

  test('scrubs native depot keys and encrypted ticket payloads', () {
    expect(
      sanitizeLogMessage('Providing decryption key for depot 42: native-key'),
      'Providing decryption key for depot 42: [redacted]',
    );
    expect(
      sanitizeLogMessage("LegacyKey: app=10 depot=42 key 'legacy-key'"),
      'LegacyKey: app=10 depot=42 key [redacted]',
    );
    expect(
      sanitizeLogMessage(
        'GetEncryptedAppTicket: AppId=10\nticket_data: native-ticket',
      ),
      'GetEncryptedAppTicket: AppId=10 [redacted ticket]',
    );
  });
}
