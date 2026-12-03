import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../core/app_paths.dart';
import '../../core/task_center.dart';
import 'log_entry.dart';

/// Scrubs untrusted diagnostic text before it enters memory, disk or exports.
String sanitizeLogMessage(String message) {
  var safe = message.replaceAllMapped(
    RegExp(r'ProcessException:([\s\S]*?)(?:\r?\n[ \t]*Command:)[^\r\n]*'),
    (match) => 'ProcessException:${match[1]}',
  );
  safe = safe.replaceAllMapped(
    RegExp(
      r'(^|\n)([ \t]*(?:authorization|proxy-authorization|cookie|set-cookie)\s*:\s*)[^\r\n]*',
      caseSensitive: false,
    ),
    (match) => '${match[1]}${match[2]}[redacted]',
  );
  safe = safe.replaceAllMapped(
    RegExp(r'''https?://[^\s<>"']+''', caseSensitive: false),
    (match) {
      final uri = Uri.tryParse(match[0]!);
      if (uri == null || !uri.hasAuthority) return '[redacted URL]';
      final path = uri.path.replaceAllMapped(
        RegExp(r'(/depot/\d+/manifest/\d+/\d+/)[^/]+', caseSensitive: false),
        (value) => '${value[1]}[redacted]',
      );
      return uri
          .replace(userInfo: '', path: path, query: '', fragment: '')
          .toString();
    },
  );
  safe = safe.replaceAll(
    RegExp(r'\bBearer\s+[^\s,;"\x27]+', caseSensitive: false),
    'Bearer [redacted]',
  );
  safe = safe.replaceAllMapped(
    RegExp(
      r'(/depot/\d+/manifest/\d+/\d+/)[^\s/?#"\x27]+',
      caseSensitive: false,
    ),
    (match) => '${match[1]}[redacted]',
  );
  safe = safe.replaceAllMapped(
    RegExp(
      r'(Providing decryption key for depot \d+:)[^\r\n]*',
      caseSensitive: false,
    ),
    (match) => '${match[1]} [redacted]',
  );
  safe = safe.replaceAllMapped(
    RegExp(
      r'''(\bLegacyKey:[^\r\n]*?\bkey\s+)('[^'\r\n]*'|"[^"\r\n]*"|\S+)''',
      caseSensitive: false,
    ),
    (match) => '${match[1]}[redacted]',
  );
  safe = safe.replaceAllMapped(
    RegExp(r'GetEncryptedAppTicket:\s*AppId=(\d+)[\s\S]*'),
    (match) => 'GetEncryptedAppTicket: AppId=${match[1]} [redacted ticket]',
  );
  safe = safe.replaceAllMapped(
    RegExp(
      r'''((?:["']?)\b(?:authorization|proxy[-_]?authorization|cookie|set[-_]?cookie|password|passwd|pwd|access[-_]?token|refresh[-_]?token|id[-_]?token|token|api[-_]?key|secret|client[-_]?secret|device[-_]?secret|private[-_]?key|session[-_]?key|ticket|request[-_]?code|manifest[-_]?request[-_]?code|code)(?:["']?)\s*[:=]\s*)(?:"[^"\r\n]*"|'[^'\r\n]*'|\[redacted\]|[^\s,;&}\]]+)''',
      caseSensitive: false,
    ),
    (match) => '${match[1]}[redacted]',
  );
  return safe;
}

class AppLogService extends ChangeNotifier {
  AppLogService({required this.paths, this.captureEnabled = true});

  static const maxEntries = 2000;
  static const maxFileBytes = 4 * 1024 * 1024;
  final AppPaths paths;
  bool captureEnabled;
  final List<LogEntry> _entries = [];
  final List<LogEntry> _pendingEntries = [];
  final Map<String, _SeenTask> _seenTasks = {};
  Future<void> _writes = Future.value();
  Future<void>? _initialization;
  Future<void>? _closing;
  TaskCenter? _tasks;
  File? _file;
  int _fileBytes = 0;
  bool _needsLineBreak = false;
  int _sequence = 0;
  int _writeGeneration = 0;
  int _snapshotRevision = 0;
  bool _ready = false;
  bool _closed = false;
  bool _disposed = false;
  Object? _persistenceError;

  List<LogEntry> get entries => List.unmodifiable(_entries);
  Object? get persistenceError => _persistenceError;
  int get snapshotRevision => _snapshotRevision;

  void setCaptureEnabled(bool enabled) {
    if (captureEnabled == enabled) return;
    captureEnabled = enabled;
    if (!enabled) {
      _writeGeneration++;
      _pendingEntries.clear();
    }
    notifyListeners();
  }

  void record(
    LogLevel level,
    String module,
    String message, {
    StackTrace? stack,
  }) {
    _record(level, module, message, stack: stack);
  }

  void _record(
    LogLevel level,
    String module,
    String message, {
    StackTrace? stack,
    DateTime? time,
  }) {
    if (_closed || _disposed || !captureEnabled) return;
    final timestamp = (time ?? DateTime.now()).toUtc().toIso8601String();
    var text = sanitizeLogMessage('$message${stack == null ? '' : '\n$stack'}');
    // Keep a single accidental payload from exceeding the rotating file limit.
    if (text.length > maxFileBytes ~/ 8) {
      text = '${text.substring(0, maxFileBytes ~/ 8)}\n[truncated]';
    }
    final entry = LogEntry(
      id: '$timestamp-${_sequence++}',
      source: LogSource.application,
      time: timestamp,
      level: level,
      module: sanitizeLogMessage(module),
      message: text,
      filePath: _ready ? _file!.path : paths.file('logs/application.jsonl'),
    );
    _entries.add(entry);
    _trim();
    _pendingEntries.add(entry);
    if (_pendingEntries.length > maxEntries) _pendingEntries.removeAt(0);
    if (_ready) {
      final generation = _writeGeneration;
      unawaited(
        _enqueue(() async {
          if (generation == _writeGeneration) await _append(entry);
        }),
      );
    }
    notifyListeners();
  }

  Future<void> initialize() {
    if (_closed || _disposed) return Future.value();
    return _initialization ??= _enqueue(_open);
  }

  /// Switches to the current configured directory without replaying old memory.
  Future<void> reopen() {
    if (_closed || _disposed) return Future.value();
    _writeGeneration++;
    _ready = false;
    return _initialization = _enqueue(_open);
  }

  Future<void> _open() async {
    final file = File(paths.file('logs/application.jsonl'));
    await file.parent.create(recursive: true);
    final previous = File(paths.file('logs/application.previous.jsonl'));
    final restored = <LogEntry>[];
    for (final source in [previous, file]) {
      if (!await source.exists()) continue;
      var number = 0;
      await for (final line
          in source
              .openRead()
              .transform(const Utf8Decoder(allowMalformed: true))
              .transform(const LineSplitter())) {
        number++;
        if (line.trim().isEmpty) continue;
        final entry = _decode(line, source.path, number);
        if (entry != null) {
          restored.add(entry);
          if (restored.length > maxEntries) restored.removeAt(0);
        }
      }
    }
    _file = file;
    _fileBytes = await file.exists() ? await file.length() : 0;
    _needsLineBreak = false;
    if (_fileBytes > 0) {
      final handle = await file.open();
      try {
        await handle.setPosition(_fileBytes - 1);
        _needsLineBreak = await handle.readByte() != 10;
      } finally {
        await handle.close();
      }
    }
    final buffered = [
      for (final entry in _pendingEntries)
        LogEntry(
          id: entry.id,
          source: entry.source,
          time: entry.time,
          level: entry.level,
          module: entry.module,
          message: entry.message,
          filePath: file.path,
        ),
    ];
    _entries
      ..clear()
      ..addAll(restored)
      ..addAll(buffered);
    _trim();
    _snapshotRevision++;
    _ready = true;
    for (final entry in buffered) {
      await _append(entry);
    }
    _persistenceError = null;
    if (!_disposed) notifyListeners();
  }

  LogEntry? _decode(String line, String path, int number) {
    // Files are a system boundary; an interrupted final JSON line is skipped.
    try {
      final value = jsonDecode(line);
      if (value is! Map<String, dynamic> ||
          value['version'] != 1 ||
          value['time'] is! String ||
          value['level'] is! String ||
          value['module'] is! String ||
          value['message'] is! String) {
        return null;
      }
      return LogEntry(
        id: '$path:$number',
        source: LogSource.application,
        time: value['time'] as String,
        level: LogLevel.values.firstWhere(
          (level) => level.name == value['level'],
          orElse: () => LogLevel.unknown,
        ),
        module: sanitizeLogMessage(value['module'] as String),
        message: sanitizeLogMessage(value['message'] as String),
        filePath: path,
        line: number,
      );
    } on FormatException {
      return null;
    }
  }

  Future<void> _append(LogEntry entry) async {
    final file = _file!;
    var bytes = utf8.encode(
      '${_needsLineBreak ? '\n' : ''}${jsonEncode({'version': 1, 'time': entry.time, 'level': entry.level.name, 'module': entry.module, 'message': entry.message})}\n',
    );
    if (_fileBytes > 0 && _fileBytes + bytes.length > maxFileBytes) {
      final previous = File('${file.parent.path}/application.previous.jsonl');
      if (await previous.exists()) await previous.delete();
      await file.rename(previous.path);
      _fileBytes = 0;
      if (_needsLineBreak) bytes = bytes.sublist(1);
    }
    await file.writeAsBytes(bytes, mode: FileMode.append, flush: true);
    _fileBytes += bytes.length;
    _needsLineBreak = false;
    _pendingEntries.removeWhere((pending) => pending.id == entry.id);
  }

  Future<void> _enqueue(Future<void> Function() action) {
    _writes = _writes.then((_) async {
      try {
        await action();
      } on Object catch (error) {
        _persistenceError = error;
        if (!_disposed) notifyListeners();
      }
    });
    return _writes;
  }

  void _trim() {
    if (_entries.length > maxEntries) {
      _entries.removeRange(0, _entries.length - maxEntries);
    }
  }

  void attachTasks(TaskCenter tasks) {
    _tasks?.removeListener(_tasksChanged);
    _seenTasks.clear();
    _tasks = tasks;
    for (final task in tasks.tasks) {
      _seenTasks[task.id] = _SeenTask(task.status, task.logs.length);
    }
    if (!_closed && !_disposed) tasks.addListener(_tasksChanged);
  }

  void _tasksChanged() {
    final tasks = _tasks!.tasks;
    final currentIds = tasks.map((task) => task.id).toSet();
    _seenTasks.removeWhere((id, _) => !currentIds.contains(id));
    for (final task in tasks.reversed) {
      final seen = _seenTasks[task.id];
      final module = 'task:${task.id}';
      if (seen == null && task.status == TaskStatus.running) {
        _record(
          LogLevel.info,
          module,
          '${task.title}: started',
          time: task.startedAt,
        );
      }
      for (final message in task.logs.skip(seen?.logCount ?? 0)) {
        record(LogLevel.info, module, message);
      }
      if (task.status != TaskStatus.running && seen?.status != task.status) {
        final error = task.error;
        final detail = error is ProcessException
            ? '${error.runtimeType}: ${error.message}'
            : error?.toString();
        record(
          task.status == TaskStatus.failed
              ? LogLevel.error
              : task.status == TaskStatus.cancelled
              ? LogLevel.warning
              : LogLevel.info,
          module,
          '${task.title}: ${task.status.name}${detail == null ? '' : '\n$detail'}',
        );
      }
      _seenTasks[task.id] = _SeenTask(task.status, task.logs.length);
    }
  }

  Future<void> flush() async {
    if (_initialization == null && _pendingEntries.isNotEmpty) {
      await initialize();
    }
    await _writes;
  }

  Future<void> close() {
    if (_closing != null) return _closing!;
    final pending = flush();
    _closed = true;
    _tasks?.removeListener(_tasksChanged);
    return _closing = pending;
  }

  @override
  void dispose() {
    unawaited(close());
    _disposed = true;
    super.dispose();
  }
}

class _SeenTask {
  const _SeenTask(this.status, this.logCount);
  final TaskStatus status;
  final int logCount;
}
