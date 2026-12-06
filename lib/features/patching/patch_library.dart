import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../core/app_paths.dart';
import '../../core/task_center.dart';
import '../tools/online/online_fix_666_service.dart';
import '../tools/online/online_services.dart';
import 'game_patch_source.dart';
import 'patch_download_store.dart';

class PatchInventoryException implements Exception {
  const PatchInventoryException(this.record, this.savedPath, this.cause);

  final GamePatchDownloadRecord record;
  final String savedPath;
  final Object cause;

  @override
  String toString() =>
      'Patch inventory registration failed: $cause ($savedPath)';
}

/// Application-owned acquisition service. Pages only observe this library;
/// closing a page does not close its catalogue client or a running download.
class PatchLibrary extends ChangeNotifier {
  PatchLibrary({
    required this.paths,
    required this.onlineFix,
    OnlineFix666Service? onlineFix666,
    GamePatchSourceService? catalog,
  }) : catalog = catalog ?? GamePatchSourceService(paths: paths),
       onlineFix666 = onlineFix666 ?? OnlineFix666Service(),
       downloads = GamePatchDownloadStore(paths),
       _ownsOnlineFix666 = onlineFix666 == null,
       _ownsCatalog = catalog == null;

  final AppPaths paths;
  final OnlineFixService onlineFix;
  final OnlineFix666Service onlineFix666;
  final GamePatchSourceService catalog;
  final GamePatchDownloadStore downloads;
  final bool _ownsCatalog;
  final bool _ownsOnlineFix666;

  File archiveFile(GamePatchDownloadRecord record) =>
      File(paths.file(record.archiveRelativePath));

  Future<GamePatchDownloadRecord> downloadPatch(
    int appId,
    GamePatchOption option, {
    TaskContext? context,
  }) => _receive(
    source: PatchSource.catalog,
    sourceUrl: option.url.toString(),
    resourceId: '$appId:${option.kind.name}:${option.suffix}',
    name: '$appId-${option.kind.name}-${option.suffix}',
    appId: appId,
    kind: option.kind,
    suffix: option.suffix,
    buildId: option.buildId,
    isConfigurationScript: false,
    context: context,
    transfer: (directory) => catalog.downloadArchive(
      appId,
      option,
      context: context,
      destinationDirectory: directory,
    ),
  );

  Future<GamePatchDownloadRecord> downloadScript(
    int appId,
    GamePatchConfigurationScript script, {
    TaskContext? context,
  }) => _receive(
    source: PatchSource.catalog,
    sourceUrl: script.url.toString(),
    resourceId: '$appId:${script.kind.name}',
    name: '$appId-${script.suffix}',
    appId: appId,
    kind: script.kind,
    suffix: script.suffix,
    isConfigurationScript: true,
    context: context,
    transfer: (directory) => catalog.downloadConfigurationScript(
      appId,
      script,
      context: context,
      destinationDirectory: directory,
    ),
  );

  Future<GamePatchDownloadRecord> downloadOnlineFix(
    OnlineFixDetail detail,
    OnlineFixFile file,
    String referer, {
    int? appId,
    TaskContext? context,
  }) => _receive(
    source: PatchSource.onlineFix,
    appId: appId,
    sourceUrl: file.url,
    resourceId: file.url,
    name: file.name,
    kind: GamePatchKind.fix,
    instructions:
        '${detail.entry.title}\n${detail.entry.url}\n\n'
        '${detail.instructions}',
    password: 'online-fix.me',
    isConfigurationScript: false,
    context: context,
    transfer: (directory) async => _inspect(
      await onlineFix.download(
        file,
        referer: referer,
        task: context,
        destinationDirectory: directory,
      ),
    ),
  );

  Future<GamePatchDownloadRecord> importArchive(
    String path, {
    int? appId,
    TaskContext? context,
  }) async {
    if (appId != null && appId <= 0) {
      throw ArgumentError.value(appId, 'appId', 'Expected a Steam AppID');
    }
    final file = File(path);
    if (!await file.exists()) {
      throw FileSystemException('Patch file does not exist', path);
    }
    final name = p.basename(file.path);
    final extension = p.extension(name).toLowerCase();
    final scriptKind = switch (extension) {
      '.vbs' => GamePatchKind.vbs,
      '.vns' => GamePatchKind.vns,
      _ => null,
    };
    return _receive(
      source: PatchSource.local,
      sourceUrl: '',
      resourceId: p.normalize(p.absolute(file.path)).toLowerCase(),
      name: name,
      appId: appId,
      kind: scriptKind,
      isConfigurationScript: scriptKind != null,
      context: context,
      transfer: (directory) async =>
          _inspect(await file.copy(p.join(directory.path, name))),
    );
  }

  Future<GamePatchDownloadRecord> bind(
    GamePatchDownloadRecord record,
    int appId,
  ) async {
    if (appId <= 0) {
      throw ArgumentError.value(appId, 'appId', 'Expected a Steam AppID');
    }
    final bound = await downloads.bind(record.id, appId);
    notifyListeners();
    return bound;
  }

  Future<void> remove(GamePatchDownloadRecord record) async {
    await downloads.remove(record.id);
    notifyListeners();
  }

  Future<GamePatchDownloadRecord> retryRegistration(
    PatchInventoryException failure, {
    TaskContext? context,
  }) async {
    context?.checkCancelled();
    final file = File(failure.savedPath);
    final inspected = await _inspect(file);
    if (inspected.sha256Digest != failure.record.archiveSha256 ||
        inspected.bytes != failure.record.bytes) {
      throw const FormatException('Received patch file changed');
    }
    context?.checkCancelled();
    final saved = await downloads.upsert(failure.record, receivedFile: file);
    context?.setOutputPath(archiveFile(saved).path);
    notifyListeners();
    return saved;
  }

  Future<GamePatchDownloadRecord> _receive({
    required PatchSource source,
    required String sourceUrl,
    required String resourceId,
    required String name,
    required bool isConfigurationScript,
    required Future<GamePatchDownloadResult> Function(Directory) transfer,
    int? appId,
    GamePatchKind? kind,
    String suffix = '',
    String? buildId,
    String instructions = '',
    String password = '',
    TaskContext? context,
  }) async {
    context?.checkCancelled();
    final incomingRoot = paths.directory('downloads/patches/.incoming');
    await incomingRoot.create(recursive: true);
    final incoming = await incomingRoot.createTemp('package-');
    var preserveReceivedFile = false;
    try {
      final result = await transfer(incoming);
      context?.checkCancelled();
      final extension = patchArchiveExtension(result.archivePath);
      final relative =
          'downloads/patches/archives/'
          '${result.sha256Digest}$extension';
      final identity = sha256
          .convert(
            utf8.encode(
              jsonEncode([source.name, resourceId, result.sha256Digest]),
            ),
          )
          .toString();
      final record = GamePatchDownloadRecord(
        id: identity,
        resourceId: sha256
            .convert(utf8.encode(jsonEncode([source.name, resourceId])))
            .toString(),
        source: source,
        name: name,
        appId: appId,
        kind: kind,
        suffix: suffix,
        buildId: buildId,
        archiveRelativePath: relative,
        archiveSha256: result.sha256Digest,
        sourceUrl: sourceUrl,
        instructions: instructions,
        password: password,
        bytes: result.bytes,
        downloadedAt: DateTime.now(),
        isConfigurationScript: isConfigurationScript,
      );
      late GamePatchDownloadRecord saved;
      try {
        saved = await downloads.upsert(
          record,
          receivedFile: File(result.archivePath),
        );
      } catch (error) {
        preserveReceivedFile = true;
        final target = archiveFile(record);
        final savedPath = await target.exists()
            ? target.path
            : result.archivePath;
        context?.setOutputPath(savedPath);
        throw PatchInventoryException(record, savedPath, error);
      }
      context?.setOutputPath(archiveFile(saved).path);
      notifyListeners();
      return saved;
    } finally {
      if (!preserveReceivedFile && await incoming.exists()) {
        await incoming.delete(recursive: true);
      }
    }
  }

  static Future<GamePatchDownloadResult> _inspect(File file) async =>
      GamePatchDownloadResult(
        archivePath: file.path,
        bytes: await file.length(),
        sha256Digest: (await sha256.bind(file.openRead()).first).toString(),
      );

  @override
  void dispose() {
    if (_ownsCatalog) catalog.close();
    if (_ownsOnlineFix666) onlineFix666.close();
    super.dispose();
  }
}
