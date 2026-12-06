import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/app/app_services.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/storage_manager.dart';
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_engine_client.dart';
import 'package:fl_steam_lua/features/logs/log_entry.dart';
import 'package:fl_steam_lua/features/tools/online/online_services.dart';
import 'package:fl_steam_lua/platform/desktop/store_extension_installer.dart';
import 'package:fl_steam_lua/platform/windows/dedicated_steam_launcher.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _Extensions extends StoreExtensionInstaller {
  _Extensions() : super(dataDirectory: 'unused');
  final previous = <String>[];

  @override
  Future<void> relocateRegistration(String previousDirectory) async {
    previous.add(previousDirectory);
  }
}

class _Launcher extends DedicatedSteamLauncher {
  @override
  Future<void> prepare({
    required String steamRoot,
    required String kernelRoot,
  }) async {
    if (p.basename(p.dirname(kernelRoot)) == 'moved') {
      throw StateError('Fixture launch configuration failed');
    }
  }
}

class _Engine implements LanTransferEngineTransport {
  _Engine({this.failStart = false});
  final bool failStart;
  final _events = StreamController<LanTransferEngineEvent>.broadcast();
  @override
  Stream<LanTransferEngineEvent> get events => _events.stream;
  @override
  bool get isRunning => false;
  @override
  Future<void> start(String dataDir) async {
    if (failStart) throw StateError('Fixture resume failed');
  }

  @override
  Future<dynamic> request(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 45),
  }) async =>
      method == 'session.list' ? {'sessions': <Object>[]} : <String, Object>{};
  @override
  Future<void> close() => _events.close();
}

void main() {
  test(
    'failed launch configuration preserves the original base path',
    () async {
      final temporary = await Directory.systemTemp.createTemp(
        'storage-launch-failure-',
      );
      final paths = AppPaths(p.join(temporary.path, 'default'));
      final services = AppServices(
        paths,
        storeExtensions: _Extensions(),
        dedicatedLauncher: _Launcher(),
        libraryProcessRunner: (_, _) async => ProcessResult(1, 0, '', ''),
        libraryProcessSnapshotReader: () async => [],
      );
      try {
        await paths.initialize();
        await services.settings.set('kernelInstallMode', 'dedicatedDirectory');
        final original = File(paths.file('data/fixture.txt'));
        await original.writeAsString('keep');
        final plan = await services.dataManagement.prepareMove(
          p.join(temporary.path, 'moved'),
        );
        await expectLater(
          services.dataManagement.move(plan!),
          throwsStateError,
        );
        expect(paths.root, paths.defaultRoot);
        expect(services.settings.storageBasePath, isEmpty);
        expect(await original.readAsString(), 'keep');
      } finally {
        await services.shutdown();
        services.dispose();
        await temporary.delete(recursive: true);
      }
    },
  );

  test('a failed engine resume still restores process monitoring', () async {
    final temporary = await Directory.systemTemp.createTemp(
      'storage-resume-failure-',
    );
    final paths = AppPaths(p.join(temporary.path, 'default'));
    var engines = 0;
    final services = AppServices(
      paths,
      storeExtensions: _Extensions(),
      libraryProcessRunner: (_, _) async => ProcessResult(1, 0, '', ''),
      libraryProcessSnapshotReader: () async => [],
      lanEngineFactory: () => _Engine(failStart: ++engines > 1),
    );
    try {
      await paths.initialize();
      await services.lanTransfer.initialize();
      await services.library.startProcessMonitoring();
      final destination = p.join(temporary.path, 'moved');
      final plan = await services.dataManagement.prepareMove(destination);
      await expectLater(
        services.dataManagement.move(plan!),
        throwsA(isA<StorageMoveCommittedException>()),
      );
      expect(paths.root, destination);
      expect(services.settings.storageBasePath, destination);
      expect(services.library.processMonitoring, isTrue);
      expect(engines, 2);
    } finally {
      await services.shutdown();
      services.dispose();
      await temporary.delete(recursive: true);
    }
  });

  test(
    'base migration keeps bootstrap settings and rebinds live services',
    () async {
      final temporary = await Directory.systemTemp.createTemp(
        'storage-lifecycle-',
      );
      final paths = AppPaths(p.join(temporary.path, 'default'));
      final originalRoot = paths.root;
      final destination = p.join(temporary.path, 'moved');
      final extensions = _Extensions();
      final services = AppServices(paths, storeExtensions: extensions);
      try {
        await paths.initialize();
        await services.settings.set('fixture', 'kept');
        await services.applicationLog.initialize();
        services.applicationLog.record(
          LogLevel.info,
          'fixture',
          'Before moving',
        );
        await services.applicationLog.flush();
        final trainer = File(paths.file('downloads/trainers/fixture.exe'));
        await trainer.parent.create(recursive: true);
        await trainer.writeAsString('fixture');
        await services.tools.trainers.saveBinding(
          TrainerBinding(
            appId: 480,
            gameName: 'Fixture',
            gameExecutable: p.join(temporary.path, 'external-game.exe'),
            trainerPath: trainer.path,
            enabled: false,
          ),
        );
        await services.tasks.run('Downloaded fixture', (task) async {
          task.setOutputPath(trainer.path);
        });
        final downloaded = services.tasks.tasks.first;
        final plan = await services.dataManagement.prepareMove(destination);
        await services.tasks.run('Move fixture', (task) async {
          await services.dataManagement.move(plan!, task: task);
        });
        services.applicationLog.record(
          LogLevel.info,
          'fixture',
          'After moving',
        );
        await services.applicationLog.flush();

        expect(paths.root, destination);
        expect(services.settings.storageBasePath, destination);
        expect(
          await File(p.join(originalRoot, 'settings.json')).exists(),
          isTrue,
        );
        expect(
          await File(p.join(destination, 'settings.json')).exists(),
          isFalse,
        );
        final movedTrainer = paths.file('downloads/trainers/fixture.exe');
        expect(await File(movedTrainer).readAsString(), 'fixture');
        expect(
          services.tools.trainers.bindings.single.trainerPath,
          movedTrainer,
        );
        expect(downloaded.outputPath, movedTrainer);
        expect(extensions.previous, [p.join(originalRoot, 'store-extension')]);
        final logs = await File(
          paths.file('logs/application.jsonl'),
        ).readAsLines();
        final messages = logs.map(
          (line) => (jsonDecode(line) as Map)['message'],
        );
        expect(messages, containsAll(['Before moving', 'After moving']));
        expect(await Directory(p.join(originalRoot, 'logs')).exists(), isFalse);

        final restartedPaths = AppPaths(originalRoot);
        final restartedSettings = SettingsStore(restartedPaths);
        await restartedSettings.load();
        restartedPaths.configureBasePath(restartedSettings.storageBasePath);
        await restartedPaths.initialize();
        for (final category in appStorageDirectories) {
          expect(
            await Directory(p.join(originalRoot, category)).exists(),
            isFalse,
          );
        }
        expect(restartedPaths.root, destination);
        restartedSettings.dispose();
      } finally {
        await services.shutdown();
        services.dispose();
        await temporary.delete(recursive: true);
      }
    },
  );
}
