import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_migration.dart';
import 'package:fl_steam_lua/features/cloud/cloud_models.dart';
import 'package:fl_steam_lua/features/cloud/cloud_remote_data.dart';
import 'package:fl_steam_lua/features/cloud/remote/remote_store.dart';

import 'support/migration_store.dart';

void main() {
  late Directory temp;
  late FixtureStore a, b;
  late Map<String, CloudTarget> targets;
  const game = CloudRemoteGame('123', 440);
  const hashA = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  List<int> state(Map<String, dynamic> files) =>
      utf8.encode(jsonEncode({'v': 1, 'cn': 3, 'files': files}));
  Map<String, dynamic> reference(String hash) => {
    'sha': hash,
    'size': 1,
    'ts': 1,
  };
  Future<RemoteStore> storeFor(String id) async => id == 'a' ? a : b;
  Future<CloudTarget> targetFor(String id) async => targets[id]!;
  CloudMigration migration() => CloudMigration(
    storeFor: storeFor,
    targetFor: targetFor,
    backupRoot: p.join(temp.path, 'backups'),
  );
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('cloud-remote-');
    a = FixtureStore();
    b = FixtureStore();
    targets = {
      for (final id in ['a', 'b'])
        id: CloudTarget(
          storageId: id,
          provider: 's3',
          fingerprint: id,
          summary: id,
        ),
    };
  });
  tearDown(() async => temp.delete(recursive: true));

  test(
    'migration previews content and backs up all conflicts before writing; source stays',
    () async {
      a.files.addAll({
        '123/440/same': [1],
        '123/440/conflict': [2],
        '123/440/new': [3],
      });
      b.files.addAll({
        '123/440/same': [1],
        '123/440/conflict': [9],
        '123/440/keep': [8],
      });
      final sourceBefore = {
        for (final entry in a.files.entries) entry.key: [...entry.value],
      };
      final tool = migration(),
          plan = await migration().preview('a', 'b', [game]);
      expect(plan.conflicts.single.path, '123/440/conflict');
      await expectLater(
        tool.copy(plan, overwriteConflicts: false),
        throwsFormatException,
      );
      var checked = false;
      b.onWrite = (_) {
        if (checked) return;
        checked = true;
        final backups = Directory(
          p.join(temp.path, 'backups'),
        ).listSync().whereType<Directory>();
        expect(backups, isNotEmpty);
        expect(
          File(p.join(backups.first.path, 'manifest.json')).existsSync(),
          isTrue,
        );
        expect(File(p.join(backups.first.path, '0.bin')).readAsBytesSync(), [
          9,
        ]);
      };
      final result = await tool.copy(plan, overwriteConflicts: true);
      expect(result.copied, {'123/440/conflict', '123/440/new'});
      expect(result.skipped, {'123/440/same'});
      expect(result.failed, isEmpty);
      expect(b.files['123/440/keep'], [8]);
      expect(a.files, sourceBefore);
      expect(b.files['123/440/conflict'], [2]);
    },
  );

  test(
    'failed or corrupt migration writes roll back and only failed items retry',
    () async {
      a.files.addAll({
        '123/440/conflict': [2],
        '123/440/new': [3],
      });
      b.files['123/440/conflict'] = [9];
      b.failWrite = '123/440/conflict';
      b.corruptWrite = '123/440/new';
      final tool = migration(),
          plan = await migration().preview('a', 'b', [game]);
      final result = await tool.copy(plan, overwriteConflicts: true);
      expect(result.failed, hasLength(2));
      expect(b.files['123/440/conflict'], [9]);
      expect(b.files.containsKey('123/440/new'), isFalse);
      final firstBackupPath = result.backupPaths.single;
      await tool.copy(
        plan,
        overwriteConflicts: true,
        previous: result,
        onlyPaths: result.failed.keys.toSet(),
      );
      expect(result.failed, isEmpty);
      expect(result.copied, hasLength(2));
      expect(result.backupPaths, hasLength(2));
      expect(result.backupPaths.first, firstBackupPath);
      for (final backupPath in result.backupPaths) {
        final manifest = jsonDecode(
          await File(p.join(backupPath, 'manifest.json')).readAsString(),
        );
        expect((manifest['files'] as List).single['path'], '123/440/conflict');
        expect(await File(p.join(backupPath, '0.bin')).readAsBytes(), [9]);
      }
      expect(a.files['123/440/conflict'], [2]);
      expect(a.files['123/440/new'], [3]);
    },
  );

  test(
    'migration rejects changed target and changed source without silent overwrites',
    () async {
      a.files['123/440/slot'] = [1];
      final tool = migration(),
          plan = await migration().preview('a', 'b', [game]);
      targets['b'] = const CloudTarget(
        storageId: 'b',
        provider: 's3',
        fingerprint: 'changed',
        summary: 'other',
      );
      await expectLater(
        tool.copy(plan, overwriteConflicts: true),
        throwsFormatException,
      );
      targets['b'] = plan.destination;
      a.files['123/440/slot'] = [2];
      final result = await tool.copy(plan, overwriteConflicts: true);
      expect(result.failed.keys, ['123/440/slot']);
      expect(b.files, isEmpty);
    },
  );

  test(
    'cancelled batch can resume without touching the source or recopying success',
    () async {
      a.files.addAll({
        '123/440/one': [1],
        '123/440/two': [2],
      });
      final task = TaskContext(TaskProgress('cancel', 'copy'), () {});
      b.onWrite = (_) => task.task.cancellationRequested = true;
      final tool = migration(),
          plan = await migration().preview('a', 'b', [game]);
      final result = CloudMigrationResult();
      await expectLater(
        tool.copy(
          plan,
          overwriteConflicts: true,
          context: task,
          previous: result,
        ),
        throwsA(isA<TaskCancelled>()),
      );
      expect(result.copied, hasLength(1));
      expect(a.files, hasLength(2));
      b.onWrite = null;
      await tool.copy(plan, overwriteConflicts: true, previous: result);
      expect(result.copied, hasLength(2));
      expect(a.files, hasLength(2));
    },
  );

  test(
    'failed payload holds game metadata until verified retry succeeds',
    () async {
      a.files.addAll({
        '123/440/blobs/save/$hashA': [1],
        '123/440/cn.cloudredirect': utf8.encode('3'),
        '123/440/state.cloudredirect': state({'save': reference(hashA)}),
      });
      b.files['123/440/state.cloudredirect'] = state({});
      final oldState = [...b.files['123/440/state.cloudredirect']!];
      b.failWrite = '123/440/blobs/save/$hashA';
      final tool = migration(),
          plan = await migration().preview('a', 'b', [game]);
      final result = await tool.copy(plan, overwriteConflicts: true);
      expect(result.failed.keys.toSet(), a.files.keys.toSet());
      expect(b.files['123/440/state.cloudredirect'], oldState);
      expect(b.files.containsKey('123/440/cn.cloudredirect'), isFalse);
      final writes = <String>[];
      b.onWrite = writes.add;
      await tool.copy(
        plan,
        overwriteConflicts: true,
        previous: result,
        onlyPaths: result.failed.keys.toSet(),
      );
      expect(result.failed, isEmpty);
      expect(writes.last, '123/440/state.cloudredirect');
      expect(
        b.files['123/440/state.cloudredirect'],
        a.files['123/440/state.cloudredirect'],
      );
    },
  );

  test('remote boundary rejects paths escaping the requested prefix', () async {
    a.forcedList = const [
      RemoteEntry(path: '123/other/slot', isDirectory: false),
    ];
    await expectLater(
      cloudRemoteInventory(a, '123/440'),
      throwsFormatException,
    );
  });
}
