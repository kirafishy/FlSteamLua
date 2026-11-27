import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../../core/task_center.dart';
import 'remote_store.dart';

/// Describes the contract reported by the installed native provider.
class CloudProviderCapabilities {
  const CloudProviderCapabilities({
    required this.provider,
    required this.layout,
    required this.requiresSteamSession,
  });

  final String provider;
  final String layout;
  final bool requiresSteamSession;

  bool get fileLayout => layout == 'files';
  bool get repositoryLayout => layout == 'repository';

  factory CloudProviderCapabilities.fromJson(Map<String, dynamic> value) {
    _requireSuccess(value);
    final provider = value['provider'];
    final layout = value['layout'];
    final requiresSession = value['requires_steam_session'];
    if (provider is! String ||
        provider.isEmpty ||
        (layout != 'files' && layout != 'repository') ||
        requiresSession is! bool) {
      throw const FormatException('Invalid native provider capabilities');
    }
    return CloudProviderCapabilities(
      provider: provider,
      layout: layout as String,
      requiresSteamSession: requiresSession,
    );
  }
}

typedef NativeProviderExecutor =
    Future<Map<String, dynamic>> Function({
      required String provider,
      required String initPath,
      required Map<String, dynamic> request,
      required bool requiresSteamSession,
      TaskContext? context,
    });

void _requireSuccess(Map<String, dynamic> value) {
  if (value['success'] == false) {
    final error = value['error'];
    if (error is! String || error.isEmpty) {
      throw const FormatException('Invalid native provider error');
    }
    throw RemoteStoreException(error);
  }
  if (value['success'] != true) {
    throw const FormatException('Invalid native provider result');
  }
}

/// Adapts logical files exposed by CloudRedirect to the common store contract.
/// Physical naming and account mapping remain entirely inside the provider.
class NativeProviderRemoteStore implements RemoteStore {
  NativeProviderRemoteStore({
    required this.provider,
    required this.initPath,
    required this.capabilities,
    required this.execute,
    this.context,
  });

  final String provider;
  final String initPath;
  final CloudProviderCapabilities capabilities;
  final NativeProviderExecutor execute;
  final TaskContext? context;
  String _identity = '';

  /// Refreshing the root listing also observes provider session changes.
  Future<String> identity() async {
    await list('');
    return _identity;
  }

  Future<Map<String, dynamic>> _run(
    String operation,
    String path, {
    String? payloadPath,
  }) async {
    context?.checkCancelled();
    final value = await execute(
      provider: provider,
      initPath: initPath,
      request: {
        'operation': operation,
        'path': path,
        'payload_path': ?payloadPath,
      },
      requiresSteamSession: capabilities.requiresSteamSession,
      context: context,
    );
    context?.checkCancelled();
    final actual = CloudProviderCapabilities.fromJson(value);
    if (actual.provider != provider ||
        actual.layout != capabilities.layout ||
        actual.requiresSteamSession != capabilities.requiresSteamSession) {
      throw const FormatException('Native provider contract changed');
    }
    return value;
  }

  static String _path(String path, {bool allowEmpty = false}) {
    final normalized = normalizeRemotePath(path);
    if ((!allowEmpty && normalized.isEmpty) ||
        path.startsWith('/') ||
        normalized.contains(':')) {
      throw const FormatException('Invalid native provider path');
    }
    return normalized;
  }

  @override
  Future<List<RemoteEntry>> list(String path) async {
    final parent = _path(path, allowEmpty: true);
    final value = await _run('list', parent);
    final files = value['entries'];
    final identity = value['identity'];
    if (value['complete'] != true ||
        files is! List ||
        identity is! String ||
        (capabilities.requiresSteamSession && identity.isEmpty)) {
      throw const FormatException('Incomplete native provider inventory');
    }
    final prefix = parent.isEmpty ? '' : '$parent/';
    final entries = <String, RemoteEntry>{};
    final seen = <String>{};
    for (final item in files) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException('Invalid native provider inventory entry');
      }
      final name = item['path'];
      final size = item['size'];
      final modified = item['modified_time'];
      if (name is! String ||
          name != _path(name) ||
          !name.startsWith(prefix) ||
          size is! int ||
          size < 0 ||
          modified is! int ||
          modified < 0 ||
          modified > 8640000000000 ||
          !seen.add(name)) {
        throw const FormatException('Invalid native provider inventory entry');
      }
      final relative = name.substring(prefix.length);
      if (relative.isEmpty) {
        throw const FormatException('Invalid native provider inventory prefix');
      }
      final separator = relative.indexOf('/');
      final isDirectory = separator >= 0;
      final child = isDirectory
          ? '$prefix${relative.substring(0, separator)}'
          : name;
      final existing = entries[child];
      if (existing != null && existing.isDirectory != isDirectory) {
        throw const FormatException('Ambiguous native provider inventory');
      }
      final modifiedAt = modified == 0
          ? null
          : DateTime.fromMillisecondsSinceEpoch(modified * 1000, isUtc: true);
      final previousTime = existing?.modifiedAt;
      entries[child] = RemoteEntry(
        path: child,
        isDirectory: isDirectory,
        size: isDirectory ? 0 : size,
        modifiedAt:
            previousTime == null ||
                modifiedAt != null && modifiedAt.isAfter(previousTime)
            ? modifiedAt
            : previousTime,
      );
    }
    _identity = identity;
    return entries.values.toList()..sort((a, b) => a.path.compareTo(b.path));
  }

  Future<T> _payload<T>(Future<T> Function(File payload) action) async {
    final directory = await Directory.systemTemp.createTemp(
      'fl-cloud-provider-payload-',
    );
    try {
      return await action(File(p.join(directory.path, 'payload.bin')));
    } finally {
      await directory.delete(recursive: true);
    }
  }

  @override
  Future<Uint8List> read(String path) => _payload((payload) async {
    final value = await _run('read', _path(path), payloadPath: payload.path);
    final size = value['size'];
    if (size is! int ||
        size < 0 ||
        size > 64 * 1024 * 1024 ||
        await payload.length() != size) {
      throw const FormatException('Invalid native provider payload size');
    }
    return payload.readAsBytes();
  });

  @override
  Future<void> write(String path, List<int> bytes) => _payload((payload) async {
    await payload.writeAsBytes(bytes, flush: true);
    final value = await _run('write', _path(path), payloadPath: payload.path);
    if (value['size'] != bytes.length) {
      throw const FormatException(
        'Native provider did not confirm payload size',
      );
    }
  });

  @override
  Future<void> delete(String path) async {
    final value = await _run('delete', _path(path));
    if (value['accepted'] != true) {
      throw const FormatException('Native provider did not accept deletion');
    }
  }

  @override
  Future<void> testConnection() async {
    await list('');
  }
}
