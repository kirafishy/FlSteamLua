import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_migration.dart';
import 'package:fl_steam_lua/features/cloud/cloud_models.dart';
import 'package:fl_steam_lua/features/cloud/cloud_remote_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/migration_store.dart';

void main() {
  late Directory root;
  late FixtureStore source, destination;
  late Map<String, CloudTarget> targets;
  late CloudMigration migration;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('migration-recovery-');
    source = FixtureStore()
      ..files.addAll({
        '123/440/save': [1],
        '123/440/new': [2],
      });
    destination = FixtureStore()..files['123/440/save'] = [9];
    targets = {
      for (final id in ['source', 'destination'])
        id: CloudTarget(
          storageId: id,
          provider: 's3',
          fingerprint: id,
          summary: id,
        ),
    };
    migration = CloudMigration(
      backupRoot: root.path,
      storeFor: (id) async => id == 'source' ? source : destination,
      targetFor: (id) async => targets[id]!,
    );
    await migration.copy(
      await migration.preview('source', 'destination', [
        const CloudRemoteGame('123', 440),
      ]),
      overwriteConflicts: true,
    );
  });
  tearDown(() async => root.delete(recursive: true));

  test(
    'migration history restores replaced files without removing additions and creates a usable undo backup',
    () async {
      final backup = (await migration.backups()).single;
      final plan = await migration.previewRestore(backup);
      expect(destination.files['123/440/save'], [1]);
      final undo = await migration.restore(plan);
      expect(destination.files['123/440/save'], [9]);
      expect(destination.files['123/440/new'], [2]);
      await migration.restore(await migration.previewRestore(undo));
      expect(destination.files['123/440/save'], [1]);
      expect(source.files['123/440/save'], [1]);
    },
  );

  test(
    'changed storage fingerprint and changed destination reject restoration without writes',
    () async {
      final backup = (await migration.backups()).single;
      final originalTarget = targets['destination']!;
      targets['destination'] = const CloudTarget(
        storageId: 'destination',
        provider: 's3',
        fingerprint: 'other',
        summary: 'other',
      );
      await expectLater(
        migration.previewRestore(backup),
        throwsFormatException,
      );
      targets['destination'] = originalTarget;
      final preview = await migration.previewRestore(backup);
      destination.files['123/440/save'] = [7];
      await expectLater(migration.restore(preview), throwsFormatException);
      expect(destination.files['123/440/save'], [7]);
      expect(await migration.backups(), hasLength(1));
    },
  );

  test(
    'corrupt backup content and unsafe manifest paths cannot be restored',
    () async {
      final backup = (await migration.backups()).single;
      final blob = File(p.join(backup.path, '0.bin'));
      await blob.writeAsBytes([99]);
      await expectLater(
        migration.previewRestore(backup),
        throwsFormatException,
      );
      await blob.writeAsBytes([9]);
      final file = File(p.join(backup.path, 'manifest.json'));
      final data =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      (data['files'] as List).first['path'] = '123/440/../../other';
      await file.writeAsString(jsonEncode(data));
      await expectLater(
        migration.previewRestore(backup),
        throwsFormatException,
      );
      expect(destination.files['123/440/save'], [1]);
    },
  );

  test(
    'failed restore rolls current content back and keeps its recovery snapshot',
    () async {
      final backup = (await migration.backups()).single;
      final plan = await migration.previewRestore(backup);
      destination.failWrite = '123/440/save';
      await expectLater(migration.restore(plan), throwsA(isA<Exception>()));
      expect(destination.files['123/440/save'], [1]);
      expect(await migration.backups(), hasLength(2));
    },
  );

  test(
    'cancelled recovery does not replace files or generate an undo snapshot',
    () async {
      final plan = await migration.previewRestore(
        (await migration.backups()).single,
      );
      final task = TaskProgress('cancel', 'Restore')
        ..cancellationRequested = true;
      await expectLater(
        migration.restore(plan, context: TaskContext(task, () {})),
        throwsA(isA<TaskCancelled>()),
      );
      expect(destination.files['123/440/save'], [1]);
      expect(await migration.backups(), hasLength(1));
    },
  );

  test(
    'undo recovery handles a file that was absent before restoration',
    () async {
      final backup = (await migration.backups()).single;
      destination.files.remove('123/440/save');
      final undo = await migration.restore(
        await migration.previewRestore(backup),
      );
      expect(destination.files['123/440/save'], [9]);
      await migration.restore(await migration.previewRestore(undo));
      expect(destination.files.containsKey('123/440/save'), isFalse);
    },
  );
}
