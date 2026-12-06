import 'dart:io';
import 'dart:typed_data';

import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/patching/offline_patch_backup.dart';
import 'package:fl_steam_lua/features/patching/steamless_options.dart';
import 'package:fl_steam_lua/features/patching/steamless_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

Uint8List _executable({int machine = 0x8664, int marker = 1}) {
  final bytes = Uint8List(0x400);
  final data = ByteData.sublistView(bytes);
  const pe = 0x80;
  final optionalSize = machine == 0x14c ? 0xe0 : 0xf0;
  const optional = pe + 24;
  final section = optional + optionalSize;
  data
    ..setUint16(0, 0x5a4d, Endian.little)
    ..setUint32(0x3c, pe, Endian.little)
    ..setUint32(pe, 0x4550, Endian.little)
    ..setUint16(pe + 4, machine, Endian.little)
    ..setUint16(pe + 6, 1, Endian.little)
    ..setUint16(pe + 20, optionalSize, Endian.little)
    ..setUint16(pe + 22, 0x22, Endian.little)
    ..setUint16(optional, machine == 0x14c ? 0x10b : 0x20b, Endian.little)
    ..setUint32(optional + 16, 0x1000, Endian.little)
    ..setUint32(optional + 56, 0x2000, Endian.little)
    ..setUint32(optional + 60, 0x200, Endian.little)
    ..setUint32(section + 8, 0x200, Endian.little)
    ..setUint32(section + 12, 0x1000, Endian.little)
    ..setUint32(section + 16, 0x200, Endian.little)
    ..setUint32(section + 20, 0x200, Endian.little)
    ..setUint32(section + 36, 0x60000020, Endian.little);
  bytes.setRange(section, section + 5, '.text'.codeUnits);
  bytes[0x200] = marker;
  return bytes;
}

Matcher _errorCode(String code) =>
    isA<SteamlessException>().having((error) => error.code, 'code', code);

void main() {
  late Directory temporary;
  late Directory game;
  late File cli;
  late File executable;
  late OfflinePatchBackupStore backup;
  late TaskContext task;
  late List<String> arguments;
  late String processExecutable;
  late String processWorkingDirectory;
  late Map<String, String> processEnvironment;
  late int processCalls;
  late int processExit;
  late String stagedInput;
  Uint8List? output;
  Future<void> Function()? beforeExit;

  Future<int> runner(
    String path,
    List<String> args, {
    required String workingDirectory,
    required Map<String, String> environment,
    required void Function(String line) onLog,
    TaskContext? task,
  }) async {
    processCalls++;
    processExecutable = path;
    arguments = args;
    processWorkingDirectory = workingDirectory;
    processEnvironment = environment;
    stagedInput = args.last;
    expect(
      await File(stagedInput).readAsBytes(),
      await executable.readAsBytes(),
    );
    if (output case final bytes?) {
      await File('$stagedInput.unpacked.exe').writeAsBytes(bytes);
    }
    onLog('[Steamless] Fixture output');
    await beforeExit?.call();
    return processExit;
  }

  setUp(() async {
    final root = Directory(
      p.join(Directory.current.path, '.temp', 'offline-native'),
    );
    await root.create(recursive: true);
    temporary = await root.createTemp('steamless-service-');
    game = await Directory(p.join(temporary.path, 'game with spaces')).create();
    final tool = await Directory(
      p.join(temporary.path, 'official tool'),
    ).create();
    cli = File(p.join(tool.path, 'Steamless.CLI.exe'));
    await cli.writeAsBytes([1]);
    executable = File(p.join(game.path, 'Fixture Game.exe'));
    await executable.writeAsBytes(_executable());
    backup = OfflinePatchBackupStore(game.path);
    task = TaskContext(TaskProgress('fixture', 'Steamless'), () {});
    arguments = [];
    processExecutable = '';
    processWorkingDirectory = '';
    processEnvironment = {};
    processCalls = 0;
    processExit = 0;
    stagedInput = '';
    output = _executable(marker: 2);
    beforeExit = null;
  });

  tearDown(() async {
    expect(
      p.isWithin(
        p.join(Directory.current.path, '.temp', 'offline-native'),
        temporary.absolute.path,
      ),
      isTrue,
    );
    await temporary.delete(recursive: true);
  });

  for (final machine in [0x14c, 0x8664]) {
    test(
      'independent CLI unpacks $machine and unified restore uses its .bak',
      () async {
        final original = _executable(machine: machine);
        final unpacked = _executable(machine: machine, marker: 2);
        await executable.writeAsBytes(original);
        output = unpacked;
        final staleOutput = File('${executable.path}.unpacked.exe');
        await staleOutput.writeAsBytes([9, 8, 7]);

        await SteamlessService.unpack(
          cli.path,
          game.path,
          executable.path,
          backup: backup,
          runner: runner,
          task: task,
        );

        expect(processCalls, 1);
        expect(processExecutable, cli.path);
        expect(arguments, ['--quiet', '--keepbind', stagedInput]);
        expect(p.isAbsolute(stagedInput), isTrue);
        expect(stagedInput, isNot(executable.path));
        expect(p.basename(stagedInput), p.basename(executable.path));
        expect(processWorkingDirectory, cli.parent.path);
        expect(processEnvironment, isEmpty);
        expect(await File(stagedInput).parent.exists(), isFalse);
        expect(await executable.readAsBytes(), unpacked);
        expect(await File('${executable.path}.bak').readAsBytes(), original);
        expect(await staleOutput.readAsBytes(), [9, 8, 7]);
        expect(await backup.hasBackup(), isTrue);
        expect(await backup.metadata(), containsPair('steamless', true));
        expect(
          await backup.metadata(),
          containsPair('executable', executable.path),
        );
        expect(task.task.outputPath, executable.path);
        expect(task.task.logs, ['[Steamless] Fixture output']);

        await backup.restore(task: task);
        expect(await executable.readAsBytes(), original);
        expect(await File('${executable.path}.bak').exists(), isFalse);
        expect(await backup.hasBackup(), isFalse);
      },
    );
  }

  test(
    'all selected options precede the staged input as supported CLI flags',
    () async {
      const options = SteamlessOptions(
        keepStub: true,
        realign: true,
        recalculateChecksum: true,
        experimental: true,
      );
      final original = await executable.readAsBytes();

      await SteamlessService.unpack(
        cli.path,
        game.path,
        executable.path,
        backup: backup,
        options: options,
        runner: runner,
      );

      expect(arguments, [
        '--quiet',
        '--keepbind',
        '--keepstub',
        '--realign',
        '--recalcchecksum',
        '--exp',
        stagedInput,
      ]);
      expect(processCalls, 1);
      expect(processWorkingDirectory, cli.parent.path);
      expect(await executable.readAsBytes(), output);
      expect(await File('${executable.path}.bak').readAsBytes(), original);
      expect(await File(stagedInput).parent.exists(), isFalse);
    },
  );

  test('disabled options omit every option flag from the CLI call', () async {
    await SteamlessService.unpack(
      cli.path,
      game.path,
      executable.path,
      backup: backup,
      options: const SteamlessOptions(keepBind: false),
      runner: runner,
    );

    expect(arguments, ['--quiet', stagedInput]);
    expect(processCalls, 1);
    expect(await executable.readAsBytes(), output);
    expect(await backup.hasBackup(), isTrue);
  });

  test(
    'preserves an existing .bak and unrelated deployment metadata',
    () async {
      final firstOriginal = _executable(marker: 9);
      await File('${executable.path}.bak').writeAsBytes(firstOriginal);
      await backup.transaction((transaction) async {
        transaction.updateMetadata({
          'build': 'fixture-build',
          'version': 'fixture-version',
        });
      });

      await SteamlessService.unpack(
        cli.path,
        game.path,
        executable.path,
        backup: backup,
        runner: runner,
      );
      output = _executable(marker: 3);
      await SteamlessService.unpack(
        cli.path,
        game.path,
        executable.path,
        backup: backup,
        runner: runner,
      );

      expect(await File('${executable.path}.bak').readAsBytes(), firstOriginal);
      final metadata = await backup.metadata();
      expect(metadata, containsPair('build', 'fixture-build'));
      expect(metadata, containsPair('version', 'fixture-version'));
      expect(metadata, containsPair('steamless', true));
      await backup.restore(executable: executable.path);
      expect(await executable.readAsBytes(), firstOriginal);
    },
  );

  test(
    'exit zero without fresh output cannot consume stale game output',
    () async {
      output = null;
      final original = await executable.readAsBytes();
      final staleOutput = File('${executable.path}.unpacked.exe');
      await staleOutput.writeAsBytes(_executable(marker: 9));

      await expectLater(
        SteamlessService.unpack(
          cli.path,
          game.path,
          executable.path,
          backup: backup,
          runner: runner,
        ),
        throwsA(_errorCode('invalidOutput')),
      );

      expect(await executable.readAsBytes(), original);
      expect(await File('${executable.path}.bak').exists(), isFalse);
      expect(await backup.hasBackup(), isFalse);
      expect(await File(stagedInput).parent.exists(), isFalse);
    },
  );

  for (final invalid in ['empty', 'truncated', 'section', 'machine', 'dll']) {
    test(
      'rejects $invalid output and leaves the original executable untouched',
      () async {
        final original = await executable.readAsBytes();
        final bytes = _executable();
        switch (invalid) {
          case 'empty':
            output = Uint8List(0);
          case 'truncated':
            output = Uint8List.sublistView(bytes, 0, 0x210);
          case 'section':
            ByteData.sublistView(
              bytes,
            ).setUint32(0x188 + 20, 0x1000, Endian.little);
            output = bytes;
          case 'machine':
            output = _executable(machine: 0x14c);
          case 'dll':
            ByteData.sublistView(
              bytes,
            ).setUint16(0x80 + 22, 0x2022, Endian.little);
            output = bytes;
        }

        await expectLater(
          SteamlessService.unpack(
            cli.path,
            game.path,
            executable.path,
            backup: backup,
            runner: runner,
          ),
          throwsA(_errorCode('invalidOutput')),
        );
        expect(await executable.readAsBytes(), original);
        expect(await File('${executable.path}.bak').exists(), isFalse);
        expect(await backup.metadata(), isNull);
      },
    );
  }

  test('nonzero CLI exit fails even when an output file exists', () async {
    processExit = 1;
    final original = await executable.readAsBytes();
    await expectLater(
      SteamlessService.unpack(
        cli.path,
        game.path,
        executable.path,
        backup: backup,
        runner: runner,
        task: task,
      ),
      throwsA(_errorCode('toolFailed')),
    );
    expect(await executable.readAsBytes(), original);
    expect(await File('${executable.path}.bak').exists(), isFalse);
    expect(task.task.logs, isNotEmpty);
    expect(await File(stagedInput).parent.exists(), isFalse);
  });

  test(
    'cancelling during the CLI keeps the original and removes staging',
    () async {
      final original = await executable.readAsBytes();
      beforeExit = () async => task.task.cancellationRequested = true;

      await expectLater(
        SteamlessService.unpack(
          cli.path,
          game.path,
          executable.path,
          backup: backup,
          runner: runner,
          task: task,
        ),
        throwsA(isA<TaskCancelled>()),
      );
      expect(await executable.readAsBytes(), original);
      expect(await File('${executable.path}.bak').exists(), isFalse);
      expect(await backup.hasBackup(), isFalse);
      expect(await File(stagedInput).parent.exists(), isFalse);
    },
  );

  test('an already cancelled task never starts the CLI', () async {
    task.task.cancellationRequested = true;
    await expectLater(
      SteamlessService.unpack(
        cli.path,
        game.path,
        executable.path,
        backup: backup,
        runner: runner,
        task: task,
      ),
      throwsA(isA<TaskCancelled>()),
    );
    expect(processCalls, 0);
  });

  test(
    'preserves an external update made while Steamless was running',
    () async {
      final updated = _executable(marker: 8);
      beforeExit = () async => executable.writeAsBytes(updated);
      await expectLater(
        SteamlessService.unpack(
          cli.path,
          game.path,
          executable.path,
          backup: backup,
          runner: runner,
        ),
        throwsA(_errorCode('sourceChanged')),
      );
      expect(await executable.readAsBytes(), updated);
      expect(await File('${executable.path}.bak').exists(), isFalse);
      expect(await backup.metadata(), isNull);
    },
  );

  test(
    'rejects an executable outside the selected game before running',
    () async {
      final outside = File(p.join(temporary.path, 'outside.exe'));
      await outside.writeAsBytes(_executable());
      await expectLater(
        SteamlessService.unpack(
          cli.path,
          game.path,
          outside.path,
          backup: backup,
          runner: runner,
        ),
        throwsA(_errorCode('invalidExecutable')),
      );
      expect(processCalls, 0);
    },
  );

  test(
    'rejects malformed input and missing CLI before creating backups',
    () async {
      await expectLater(
        SteamlessService.unpack(
          p.join(temporary.path, 'missing.exe'),
          game.path,
          executable.path,
          backup: backup,
          runner: runner,
        ),
        throwsA(_errorCode('notInstalled')),
      );
      await executable.writeAsBytes([0x4d, 0x5a]);
      await expectLater(
        SteamlessService.unpack(
          cli.path,
          game.path,
          executable.path,
          backup: backup,
          runner: runner,
        ),
        throwsA(_errorCode('invalidExecutable')),
      );
      expect(processCalls, 0);
      expect(await backup.metadata(), isNull);
    },
  );
}
