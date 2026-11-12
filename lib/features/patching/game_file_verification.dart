import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../core/game_entry.dart';
import '../../core/task_center.dart';
import '../library/kv1.dart';
import '../steam_protocol/manifest/depot_manifest.dart';
import '../tools/tools_service.dart';

enum GameFileState { verified, missing, changed, unexpected, unverified }

class GameFileCheck {
  const GameFileCheck({
    required this.path,
    required this.state,
    this.depotId,
    this.expectedSize,
    this.actualSize,
    this.hashChecked = false,
  });

  final String path;
  final GameFileState state;
  final int? depotId;
  final int? expectedSize;
  final int? actualSize;
  final bool hashChecked;
}

class GameFileVerificationResult {
  const GameFileVerificationResult({
    required this.files,
    required this.warnings,
    required this.depotCount,
    required this.manifestCount,
  });

  final List<GameFileCheck> files;
  final List<String> warnings;
  final int depotCount;
  final int manifestCount;

  int get verifiedCount =>
      files.where((file) => file.state == GameFileState.verified).length;
  int get missingCount =>
      files.where((file) => file.state == GameFileState.missing).length;
  int get changedCount =>
      files.where((file) => file.state == GameFileState.changed).length;
  int get unexpectedCount =>
      files.where((file) => file.state == GameFileState.unexpected).length;
  int get unverifiedCount =>
      files.where((file) => file.state == GameFileState.unverified).length;
  int get issueCount => missingCount + changedCount;
}

class GameFileVerificationService {
  GameFileVerificationService({required this.tools});

  final ToolsService tools;

  Future<GameFileVerificationResult> verify(
    GameEntry game, {
    TaskContext? context,
  }) async {
    final gameDirectory = game.installPath;
    final library = game.libraryPath;
    if (gameDirectory == null || !await Directory(gameDirectory).exists()) {
      throw const FileSystemException('Game directory is not installed');
    }
    if (library == null) {
      throw const FileSystemException('Steam library path is unavailable');
    }
    final installed = await _installedManifests(game);
    if (installed.isEmpty) {
      throw const FormatException(
        'No installed depot manifests were found in appmanifest',
      );
    }
    final keys = await _depotKeys(game);
    final depotCaches = await _depotCacheDirectories(game);
    return _runVerificationWorker(
      gameDirectory: gameDirectory,
      installed: installed,
      depotCaches: depotCaches,
      keys: keys,
      task: context,
    );
  }

  Future<Map<int, String>> _installedManifests(GameEntry game) async {
    try {
      return await tools.installedManifests(game);
    } catch (error) {
      throw FormatException('Could not read appmanifest: $error');
    }
  }

  Future<Map<int, Uint8List>> _depotKeys(GameEntry game) async {
    final result = <int, Uint8List>{};
    if (!game.hasLua) return result;
    try {
      for (final depot in await tools.depots(game)) {
        final raw = depot.key;
        if (raw == null || raw.isEmpty) continue;
        final bytes = _decodeKey(raw);
        if (bytes != null) result[depot.id] = bytes;
      }
    } catch (_) {
      // A missing or malformed Lua file only limits encrypted manifests.
    }
    return result;
  }

  Future<Set<String>> _depotCacheDirectories(GameEntry game) async {
    final roots = <String>{};
    if (game.libraryPath case final library?) {
      roots.add(p.normalize(p.absolute(library)));
    }
    final steam = tools.settings.steamPath.trim();
    if (steam.isNotEmpty) roots.add(p.normalize(p.absolute(steam)));
    if (steam.isNotEmpty) {
      final vdf = File(p.join(steam, 'steamapps', 'libraryfolders.vdf'));
      if (await vdf.exists()) {
        final parsed = Kv1.parse(await vdf.readAsString());
        final listing = parsed['libraryfolders'] as Map? ?? parsed;
        for (final value in listing.values) {
          final path = value is Map
              ? '${value['path'] ?? ''}'.trim()
              : '$value'.trim();
          if (path.isNotEmpty) roots.add(p.normalize(p.absolute(path)));
        }
      }
    }
    return {
      for (final root in roots) p.join(root, 'depotcache'),
      for (final root in roots) p.join(root, 'steamapps', 'depotcache'),
    };
  }

  static Uint8List? _decodeKey(String value) {
    final clean = value.trim();
    if (RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(clean)) {
      return Uint8List.fromList([
        for (var index = 0; index < clean.length; index += 2)
          int.parse(clean.substring(index, index + 2), radix: 16),
      ]);
    }
    try {
      final bytes = base64Decode(clean);
      return bytes.length == 32 ? Uint8List.fromList(bytes) : null;
    } on FormatException {
      return null;
    }
  }

  static String _normalizeRelativePath(String value) {
    final normalized = value.replaceAll('\\', '/');
    final parts = p.posix
        .normalize(normalized)
        .split('/')
        .where((part) => part.isNotEmpty && part != '.');
    final result = parts.join('/');
    return result == '..' || result.startsWith('../') ? '' : result;
  }

  static bool _sameBytes(List<int> left, List<int> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }

  static String _hex(List<int> bytes) =>
      bytes.map((value) => value.toRadixString(16).padLeft(2, '0')).join();
}

class _VerificationStart {
  const _VerificationStart({
    required this.gameDirectory,
    required this.installed,
    required this.depotCaches,
    required this.keys,
    required this.output,
    required this.cancelled,
  });

  final String gameDirectory;
  final Map<int, String> installed;
  final Set<String> depotCaches;
  final Map<int, Uint8List> keys;
  final SendPort output;
  final bool cancelled;
}

class _VerificationReady {
  const _VerificationReady(this.cancel);
  final SendPort cancel;
}

class _VerificationProgress {
  const _VerificationProgress(this.message, this.value);
  final String message;
  final double value;
}

class _VerificationDone {
  const _VerificationDone(this.result);
  final GameFileVerificationResult result;
}

class _VerificationCancelled {
  const _VerificationCancelled();
}

class _VerificationFailed {
  const _VerificationFailed(this.message, this.stack);
  final String message;
  final String stack;
}

Future<GameFileVerificationResult> _runVerificationWorker({
  required String gameDirectory,
  required Map<int, String> installed,
  required Set<String> depotCaches,
  required Map<int, Uint8List> keys,
  required TaskContext? task,
}) async {
  final output = ReceivePort();
  final ready = Completer<SendPort>();
  final completed = Completer<GameFileVerificationResult>();
  Timer? cancellationPoll;
  Isolate? isolate;
  final subscription = output.listen((Object? value) {
    if (value is _VerificationReady) {
      if (!ready.isCompleted) ready.complete(value.cancel);
      if (task != null) {
        if (task.isCancelled) {
          value.cancel.send('cancel');
        } else {
          cancellationPoll ??= Timer.periodic(
            const Duration(milliseconds: 100),
            (_) {
              if (task.isCancelled) value.cancel.send('cancel');
            },
          );
        }
      }
    } else if (value is _VerificationProgress) {
      task?.report(value.message, value.value);
    } else if (value is _VerificationDone) {
      if (!completed.isCompleted) completed.complete(value.result);
    } else if (value is _VerificationCancelled) {
      if (!completed.isCompleted) {
        completed.completeError(const TaskCancelled());
      }
    } else if (value is _VerificationFailed) {
      if (!completed.isCompleted) {
        completed.completeError(RemoteError(value.message, value.stack));
      }
    }
  });
  try {
    isolate = await Isolate.spawn(
      _verificationIsolateMain,
      _VerificationStart(
        gameDirectory: gameDirectory,
        installed: installed,
        depotCaches: depotCaches,
        keys: keys,
        output: output.sendPort,
        cancelled: task?.isCancelled ?? false,
      ),
    );
    await ready.future;
    return await completed.future;
  } finally {
    cancellationPoll?.cancel();
    await subscription.cancel();
    output.close();
    isolate?.kill(priority: Isolate.immediate);
  }
}

Future<void> _verificationIsolateMain(_VerificationStart start) async {
  final control = ReceivePort();
  var cancelled = start.cancelled;
  control.listen((Object? value) {
    if (value == 'cancel') cancelled = true;
  });
  start.output.send(_VerificationReady(control.sendPort));
  void checkCancelled() {
    if (cancelled) throw const TaskCancelled();
  }

  try {
    final result = await _verifyFilesInIsolate(
      gameDirectory: start.gameDirectory,
      installed: start.installed,
      depotCaches: start.depotCaches,
      keys: start.keys,
      checkCancelled: checkCancelled,
      report: (message, value) =>
          start.output.send(_VerificationProgress(message, value)),
    );
    start.output.send(_VerificationDone(result));
  } on TaskCancelled {
    start.output.send(const _VerificationCancelled());
  } catch (error, stack) {
    start.output.send(_VerificationFailed('$error', '$stack'));
  } finally {
    control.close();
  }
}

Future<GameFileVerificationResult> _verifyFilesInIsolate({
  required String gameDirectory,
  required Map<int, String> installed,
  required Set<String> depotCaches,
  required Map<int, Uint8List> keys,
  required void Function() checkCancelled,
  required void Function(String message, double value) report,
}) async {
  File? findManifest(int depotId, String manifestId) {
    for (final directory in depotCaches) {
      final file = File(p.join(directory, '${depotId}_$manifestId.manifest'));
      if (file.existsSync()) return file;
    }
    return null;
  }

  final expected = <String, _ExpectedFile>{};
  final warnings = <String>[];
  var manifestCount = 0;
  final installedEntries = installed.entries.toList();
  for (var index = 0; index < installedEntries.length; index++) {
    checkCancelled();
    final entry = installedEntries[index];
    final depotId = entry.key;
    final manifestId = entry.value;
    report(
      'Reading manifest ${index + 1}/${installedEntries.length}',
      0.02 + .13 * (index + 1) / installedEntries.length,
    );
    final manifestFile = findManifest(depotId, manifestId);
    if (manifestFile == null) {
      warnings.add('Missing manifest: ${depotId}_$manifestId.manifest');
      continue;
    }
    final DepotManifest manifest;
    try {
      manifest = DepotManifest.parse(
        await manifestFile.readAsBytes(),
        depotKey: keys[depotId],
      );
    } catch (error) {
      warnings.add('${p.basename(manifestFile.path)}: $error');
      continue;
    }
    if (manifest.depotId != depotId ||
        manifest.manifestGid != BigInt.parse(manifestId)) {
      warnings.add(
        '${p.basename(manifestFile.path)} does not match the installed depot',
      );
      continue;
    }
    if (manifest.filenamesEncrypted) {
      warnings.add(
        '${p.basename(manifestFile.path)}: depot key is unavailable',
      );
      continue;
    }
    manifestCount++;
    for (final file in manifest.files) {
      final relative = GameFileVerificationService._normalizeRelativePath(
        file.fileName,
      );
      if (relative.isEmpty) continue;
      final key = relative.toLowerCase();
      final previous = expected[key];
      final candidate = _ExpectedFile(
        path: relative,
        depotId: depotId,
        size: file.size,
        sha: file.sha,
      );
      if (previous != null &&
          (previous.size != candidate.size ||
              !GameFileVerificationService._sameBytes(
                previous.sha,
                candidate.sha,
              ))) {
        warnings.add(
          'Files overlap between depot $depotId and ${previous.depotId}: $relative',
        );
        continue;
      }
      expected[key] = candidate;
    }
  }
  report('Manifests parsed', .15);
  if (expected.isEmpty && warnings.isEmpty) {
    warnings.add('No files were found in installed manifests.');
  } else if (manifestCount < installed.length) {
    warnings.add(
      manifestCount == 0
          ? 'Manifest comparison is unavailable; showing a file inventory only.'
          : 'Some installed depots could not be checked; unmatched files are listed as unverified.',
    );
  }

  checkCancelled();
  report('Scanning installed files', .18);
  final actualFiles = <String, _ActualFile>{};
  var scannedFiles = 0;
  await for (final entity in Directory(
    gameDirectory,
  ).list(recursive: true, followLinks: false)) {
    checkCancelled();
    if (entity is! File) continue;
    final relative = GameFileVerificationService._normalizeRelativePath(
      p.relative(entity.path, from: gameDirectory),
    );
    if (relative.isEmpty) continue;
    actualFiles[relative.toLowerCase()] = _ActualFile(
      path: relative,
      size: await entity.length(),
    );
    scannedFiles++;
    if (scannedFiles % 250 == 0) {
      report('Scanned $scannedFiles files', .18);
    }
  }
  report('Scanned $scannedFiles files', .35);

  final checks = <GameFileCheck>[];
  final hashCandidates = <_HashCandidate>[];
  final entries = expected.values.toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final item in entries) {
    checkCancelled();
    final key = item.path.toLowerCase();
    final actual = actualFiles.remove(key);
    if (actual == null) {
      checks.add(
        GameFileCheck(
          path: item.path,
          state: GameFileState.missing,
          depotId: item.depotId,
          expectedSize: item.size,
        ),
      );
      continue;
    }
    if (actual.size != item.size) {
      checks.add(
        GameFileCheck(
          path: item.path,
          state: GameFileState.changed,
          depotId: item.depotId,
          expectedSize: item.size,
          actualSize: actual.size,
        ),
      );
    } else if (item.sha.isNotEmpty) {
      hashCandidates.add(
        _HashCandidate(
          item: item,
          file: File(p.join(gameDirectory, actual.path)),
          actualSize: actual.size,
        ),
      );
    } else {
      checks.add(
        GameFileCheck(
          path: item.path,
          state: GameFileState.verified,
          depotId: item.depotId,
          expectedSize: item.size,
          actualSize: actual.size,
        ),
      );
    }
  }

  const hashBatchSize = 4;
  var hashed = 0;
  for (
    var offset = 0;
    offset < hashCandidates.length;
    offset += hashBatchSize
  ) {
    checkCancelled();
    final end = (offset + hashBatchSize)
        .clamp(0, hashCandidates.length)
        .toInt();
    final batch = hashCandidates.sublist(offset, end);
    final results = await Future.wait(
      batch.map((candidate) async {
        checkCancelled();
        final digest = await sha1
            .bind(_cancellableFileStream(candidate.file, checkCancelled))
            .first;
        return GameFileCheck(
          path: candidate.item.path,
          state:
              digest.toString() ==
                  GameFileVerificationService._hex(candidate.item.sha)
              ? GameFileState.verified
              : GameFileState.changed,
          depotId: candidate.item.depotId,
          expectedSize: candidate.item.size,
          actualSize: candidate.actualSize,
          hashChecked: true,
        );
      }),
    );
    checks.addAll(results);
    hashed += batch.length;
    report(
      'Verified $hashed/${hashCandidates.length}',
      .35 + .55 * hashed / hashCandidates.length,
    );
  }
  report('File hashes checked', .9);

  final unexpected = <GameFileCheck>[];
  final unverified = <GameFileCheck>[];
  for (final actual in actualFiles.values) {
    checkCancelled();
    final check = GameFileCheck(
      path: actual.path,
      state: manifestCount < installed.length
          ? GameFileState.unverified
          : GameFileState.unexpected,
      actualSize: actual.size,
    );
    if (check.state == GameFileState.unexpected) {
      unexpected.add(check);
    } else {
      unverified.add(check);
    }
  }
  unexpected.sort((a, b) => a.path.compareTo(b.path));
  unverified.sort((a, b) => a.path.compareTo(b.path));
  checks.sort((a, b) => a.path.compareTo(b.path));
  checks.addAll(unexpected);
  checks.addAll(unverified);
  report('Verification complete', 1);
  return GameFileVerificationResult(
    files: checks,
    warnings: warnings,
    depotCount: installed.length,
    manifestCount: manifestCount,
  );
}

Stream<List<int>> _cancellableFileStream(
  File file,
  void Function() checkCancelled,
) => file.openRead().transform(
  StreamTransformer<List<int>, List<int>>.fromHandlers(
    handleData: (data, sink) {
      checkCancelled();
      sink.add(data);
    },
  ),
);

class _ActualFile {
  const _ActualFile({required this.path, required this.size});

  final String path;
  final int size;
}

class _HashCandidate {
  const _HashCandidate({
    required this.item,
    required this.file,
    required this.actualSize,
  });

  final _ExpectedFile item;
  final File file;
  final int actualSize;
}

class _ExpectedFile {
  const _ExpectedFile({
    required this.path,
    required this.depotId,
    required this.size,
    required this.sha,
  });

  final String path;
  final int depotId;
  final int size;
  final List<int> sha;
}
