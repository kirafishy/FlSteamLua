import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../core/task_center.dart';
import 'offline_patch_backup.dart';
import 'steamless_options.dart';

class SteamlessException implements Exception {
  const SteamlessException(this.code, [this.details = '']);

  final String code;
  final String details;

  @override
  String toString() => details.isEmpty ? code : '$code: $details';
}

typedef SteamlessProcessRunner =
    Future<int> Function(
      String executable,
      List<String> arguments, {
      required String workingDirectory,
      required Map<String, String> environment,
      required void Function(String line) onLog,
      TaskContext? task,
    });

/// Explicitly unpacks one executable through the independently installed CLI.
///
/// The official CLI accepts [SteamlessOptions] and loads its own Plugins
/// directory. It writes `<input>.unpacked.exe`; it does not replace the input.
/// Work stays in a fresh temporary directory until a valid PE is available.
abstract final class SteamlessService {
  static Future<void> unpack(
    String cliExecutable,
    String gameDirectory,
    String executable, {
    required OfflinePatchBackupStore backup,
    SteamlessOptions options = const SteamlessOptions(),
    SteamlessProcessRunner? runner,
    TaskContext? task,
  }) async {
    task?.checkCancelled();
    if (!p.isAbsolute(gameDirectory) ||
        !await Directory(gameDirectory).exists()) {
      throw const SteamlessException('invalidDirectory');
    }
    final root = await Directory(gameDirectory).resolveSymbolicLinks();
    if (!p.isAbsolute(executable) ||
        p.extension(executable).toLowerCase() != '.exe' ||
        !await File(executable).exists()) {
      throw SteamlessException('invalidExecutable', executable);
    }
    final target = await File(executable).resolveSymbolicLinks();
    if (!p.isWithin(root, target)) {
      throw SteamlessException('invalidExecutable', executable);
    }
    if (!p.isAbsolute(cliExecutable) || !await File(cliExecutable).exists()) {
      throw SteamlessException('notInstalled', cliExecutable);
    }
    final cli = p.normalize(cliExecutable);
    final original = await File(target).readAsBytes();
    final machine = _peMachine(original);
    if (machine == null) {
      throw SteamlessException('invalidExecutable', target);
    }
    final originalDigest = sha256.convert(original);
    final staging = await Directory.systemTemp.createTemp(
      'flsteamlua-steamless-',
    );
    try {
      final input = File(p.join(staging.path, p.basename(target)));
      await input.writeAsBytes(original, flush: true);
      task?.checkCancelled();
      final exit = await (runner ?? _runProcess)(
        cli,
        ['--quiet', ...options.arguments, input.path],
        workingDirectory: p.dirname(cli),
        environment: const {},
        onLog: (line) => task?.log(line),
        task: task,
      );
      task?.checkCancelled();
      if (exit != 0) {
        throw SteamlessException('toolFailed', '$exit');
      }
      final output = File('${input.path}.unpacked.exe');
      if (!await output.exists()) {
        throw SteamlessException('invalidOutput', target);
      }
      final unpacked = await output.readAsBytes();
      if (_peMachine(unpacked) != machine) {
        throw SteamlessException('invalidOutput', target);
      }
      task?.checkCancelled();
      await backup.transaction((transaction) async {
        // The game executable may have been updated while the CLI was working.
        final currentDigest = sha256.convert(await File(target).readAsBytes());
        if (currentDigest != originalDigest) {
          throw SteamlessException('sourceChanged', target);
        }
        await transaction.writeBytes(target, unpacked);
        transaction.updateMetadata({'executable': target, 'steamless': true});
      }, task: task);
      task?.setOutputPath(target);
    } finally {
      await staging.delete(recursive: true);
    }
  }

  /// Checks the process output at its file boundary before replacing a game EXE.
  static int? _peMachine(Uint8List bytes) {
    if (bytes.length < 64 || bytes[0] != 0x4d || bytes[1] != 0x5a) return null;
    final data = ByteData.sublistView(bytes);
    final pe = data.getUint32(0x3c, Endian.little);
    if (pe < 64 ||
        pe + 24 > bytes.length ||
        data.getUint32(pe, Endian.little) != 0x4550) {
      return null;
    }
    final machine = data.getUint16(pe + 4, Endian.little);
    if (machine != 0x14c && machine != 0x8664) return null;
    final sectionCount = data.getUint16(pe + 6, Endian.little);
    final optionalSize = data.getUint16(pe + 20, Endian.little);
    final characteristics = data.getUint16(pe + 22, Endian.little);
    final optional = pe + 24;
    final sections = optional + optionalSize;
    if (sectionCount == 0 ||
        optionalSize < (machine == 0x14c ? 96 : 112) ||
        sections + sectionCount * 40 > bytes.length ||
        characteristics & 0x0002 == 0 ||
        characteristics & 0x2000 != 0 ||
        data.getUint16(optional, Endian.little) !=
            (machine == 0x14c ? 0x10b : 0x20b)) {
      return null;
    }
    final headersSize = data.getUint32(optional + 60, Endian.little);
    if (headersSize < sections + sectionCount * 40 ||
        headersSize > bytes.length ||
        data.getUint32(optional + 56, Endian.little) < headersSize) {
      return null;
    }
    var executableSection = false;
    for (var index = 0; index < sectionCount; index++) {
      final section = sections + index * 40;
      final size = data.getUint32(section + 16, Endian.little);
      final offset = data.getUint32(section + 20, Endian.little);
      if (size == 0) continue;
      if (offset < headersSize || offset + size > bytes.length) return null;
      if (data.getUint32(section + 36, Endian.little) & 0x20000000 != 0) {
        executableSection = true;
      }
    }
    return executableSection ? machine : null;
  }

  static Future<int> _runProcess(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
    required Map<String, String> environment,
    required void Function(String line) onLog,
    TaskContext? task,
  }) async {
    final process = await Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
      runInShell: false,
      mode: ProcessStartMode.normal,
    );
    await process.stdin.close();
    final stdout = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .forEach(onLog);
    final stderr = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .forEach(onLog);
    final cancellation = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (task?.isCancelled == true) process.kill();
    });
    try {
      final exit = await process.exitCode;
      await Future.wait([stdout, stderr]);
      task?.checkCancelled();
      return exit;
    } finally {
      cancellation.cancel();
    }
  }
}
