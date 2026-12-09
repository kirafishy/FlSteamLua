// Adapted from Fluent-Steam-Lua's content_log monitor and code/CDN fetcher.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../core/download_manager.dart';
import '../../core/task_center.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

class ManifestRequest {
  const ManifestRequest(this.appId, this.depotId, this.manifestId);
  final int appId;
  final int depotId;
  final String manifestId;

  static ManifestRequest? parse(String line) {
    final match = RegExp(
      r'BYldRequestDepotManifest\(App:\s*(\d+),\s*Depot:\s*(\d+),\s*Manifest:\s*(\d+)',
    ).firstMatch(line);
    if (match == null) return null;
    final appId = int.tryParse(match[1]!);
    final depotId = int.tryParse(match[2]!);
    if (appId == null || depotId == null || appId <= 0 || depotId <= 0) {
      return null;
    }
    return ManifestRequest(appId, depotId, match[3]!);
  }
}

typedef ManifestDownloader = Future<void> Function(
  ManifestRequest request,
  TaskContext task,
);

class ManifestMonitor extends ChangeNotifier {
  ManifestMonitor({
    required this.tasks,
    required this.download,
    required this.localizations,
    this.interval = const Duration(milliseconds: 500),
    this.pacing = const Duration(milliseconds: 800),
  });
  final TaskCenter tasks;
  final ManifestDownloader download;
  final AppLocalizations Function() localizations;
  final Duration interval;
  final Duration pacing;
  final List<String> logs = [];
  final Set<String> _seen = {};
  final List<ManifestRequest> _queue = [];
  Timer? _timer;
  TaskContext? _activeTask;
  int _generation = 0;
  String? _path;
  int _offset = 0;
  String _partial = '';
  bool _polling = false;
  bool _working = false;
  bool _disposed = false;
  bool get isRunning => _timer != null;

  Future<void> start(String steamPath, {bool fromBeginning = false}) async {
    if (isRunning) return;
    final generation = ++_generation;
    final file = File(p.join(steamPath, 'logs', 'content_log.txt'));
    final exists = await file.exists();
    if (generation != _generation) return;
    if (!exists) {
      throw FileSystemException('Steam content log not found', file.path);
    }
    final offset = fromBeginning ? 0 : await file.length();
    if (generation != _generation) return;
    _path = file.path;
    _offset = offset;
    _seen.clear();
    _queue.clear();
    _partial = '';
    _log('Monitoring ${file.path}');
    _timer = Timer.periodic(interval, (_) => unawaited(poll()));
    notifyListeners();
  }

  Future<void> poll() async {
    if (_polling || _path == null || !isRunning) return;
    _polling = true;
    final generation = _generation;
    var offset = _offset;
    var partial = _partial;
    try {
      final file = File(_path!);
      final length = await file.length();
      if (generation != _generation) return;
      final rotated = length < offset;
      if (rotated) {
        offset = 0;
        partial = '';
      }
      if (length == offset) {
        _offset = offset;
        _partial = partial;
        if (rotated) _log('Steam rotated the content log');
        return;
      }
      final handle = await file.open();
      Uint8List bytes;
      try {
        await handle.setPosition(offset);
        bytes = await handle.read(length - offset);
        offset += bytes.length;
      } finally {
        await handle.close();
      }
      if (generation != _generation) return;
      final text = partial + utf8.decode(bytes, allowMalformed: true);
      final lines = text.split('\n');
      _offset = offset;
      _partial = lines.removeLast();
      if (rotated) _log('Steam rotated the content log');
      for (final line in lines) {
        final request = ManifestRequest.parse(line);
        if (request == null) continue;
        final key = '${request.depotId}:${request.manifestId}';
        if (!_seen.add(key)) continue;
        if (_seen.length > 10000) _seen.clear();
        _queue.add(request);
        _log(
          'App ${request.appId}: depot ${request.depotId}, manifest ${request.manifestId}',
        );
      }
      unawaited(_drain());
    } catch (error) {
      if (generation == _generation) {
        _log(error.toString());
        stop();
      }
    } finally {
      _polling = false;
    }
  }

  Future<void> _drain() async {
    if (_working) return;
    _working = true;
    final generation = _generation;
    try {
      while (_queue.isNotEmpty && isRunning && generation == _generation) {
        final request = _queue.removeAt(0);
        try {
          await tasks.run(
            localizations().manifestMonitorTaskTitle(request.depotId),
            (task) async {
              _activeTask = task;
              if (generation != _generation) tasks.cancel(task.task.id);
              task.checkCancelled();
              await download(request, task);
              task.checkCancelled();
            },
            appId: request.appId,
          );
          if (generation == _generation) {
            _log('Saved ${request.depotId}_${request.manifestId}.manifest');
          }
        } catch (error) {
          if (generation == _generation) {
            _log('Depot ${request.depotId}: $error');
          }
        } finally {
          _activeTask = null;
        }
        if (_queue.isNotEmpty && isRunning && generation == _generation) {
          await Future<void>.delayed(pacing);
        }
      }
    } finally {
      _working = false;
      if (_queue.isNotEmpty && isRunning) unawaited(_drain());
    }
  }

  void _log(String message) {
    if (_disposed) return;
    logs.add('${DateTime.now().toIso8601String()} $message');
    if (logs.length > 500) logs.removeAt(0);
    notifyListeners();
  }

  void stop() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    _queue.clear();
    if (_activeTask case final task?) tasks.cancel(task.task.id);
    notifyListeners();
  }

  void clearLogs() {
    logs.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _timer?.cancel();
    _timer = null;
    _queue.clear();
    if (_activeTask case final task?) tasks.cancel(task.task.id);
    super.dispose();
  }
}

class ManifestCdnDownloader {
  ManifestCdnDownloader({
    http.Client? client,
    required this.resolveCode,
    required this.localizations,
    this.cdnHost = 'steampipe.akamaized.net',
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null;
  final http.Client _client;
  final bool _ownsClient;
  final AppLocalizations Function() localizations;
  late final DownloadManager _downloads = DownloadManager(_client);
  final Future<String> Function({
    required int appId,
    required int depotId,
    required String gid,
  })
  resolveCode;
  final String cdnHost;

  Future<File> download(
    String steamPath,
    ManifestRequest request,
    TaskContext task,
  ) async {
    if (request.appId <= 0 ||
        request.depotId <= 0 ||
        !RegExp(r'^[1-9]\d*$').hasMatch(request.manifestId)) {
      throw const FormatException('Invalid manifest request');
    }
    task.checkCancelled();
    task.reportProgress(localizations().manifestProgressResolvingCode);
    final code = await resolveCode(
      appId: request.appId,
      depotId: request.depotId,
      gid: request.manifestId,
    );
    task.checkCancelled();
    final cdn = Uri.https(
      cdnHost,
      '/depot/${request.depotId}/manifest/${request.manifestId}/5/$code',
    );
    final response = await _downloads.bytes(
      cdn,
      task: task,
      requestTimeout: const Duration(seconds: 25),
      maxBytes: 128 * 1024 * 1024,
      label: localizations().manifestProgressDownloading(cdnHost),
    );
    final bytes = unwrapManifest(response);
    task.checkCancelled();
    final directory = Directory(p.join(steamPath, 'depotcache'));
    await directory.create(recursive: true);
    final output = File(
      p.join(
        directory.path,
        '${request.depotId}_${request.manifestId}.manifest',
      ),
    );
    final temporary = File('${output.path}.flsteamlua.tmp');
    try {
      await temporary.writeAsBytes(bytes, flush: true);
      task.checkCancelled();
      await temporary.rename(output.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
    task.reportProgress(output.path, 1);
    task.setOutputPath(output.path);
    return output;
  }

  static List<int> unwrapManifest(List<int> input) {
    if (input.length > 128 * 1024 * 1024) {
      throw const FormatException('Manifest is too large');
    }
    var bytes = input;
    if (input.length >= 4 && input[0] == 0x50 && input[1] == 0x4b) {
      final archive = ZipDecoder().decodeBytes(input);
      final files = archive.files.where((file) => file.isFile).toList();
      final z = files.where((file) => file.name == 'z').firstOrNull;
      final entry = z ?? (files.length == 1 ? files.single : null);
      if (entry == null || entry.size > 128 * 1024 * 1024) {
        throw const FormatException('Invalid manifest archive');
      }
      bytes = entry.content;
    }
    const magic = [0xd0, 0x17, 0xf6, 0x71];
    if (bytes.length < 32 || !listEquals(bytes.take(4).toList(), magic)) {
      throw const FormatException('Invalid manifest magic');
    }
    return bytes;
  }

  void dispose() {
    if (_ownsClient) _client.close();
  }
}
