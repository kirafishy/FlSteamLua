import 'dart:typed_data';

import 'package:fl_steam_lua/features/cloud/remote/remote_store.dart';

class FixtureStore implements RemoteStore {
  final files = <String, List<int>>{};
  final deleted = <String>[];
  String? failList, failDelete, failWrite, corruptWrite;
  void Function(String)? onWrite;
  List<RemoteEntry>? forcedList;
  @override
  Future<List<RemoteEntry>> list(String path) async {
    if (path == failList) throw const RemoteStoreException('incomplete page');
    if (forcedList != null) return forcedList!;
    final entries = <String, RemoteEntry>{};
    final prefix = path.isEmpty ? '' : '$path/';
    for (final entry in files.entries.where(
      (entry) => entry.key.startsWith(prefix),
    )) {
      final relative = entry.key.substring(prefix.length);
      final segment = relative.split('/').first;
      final name = '$prefix$segment';
      entries[name] = RemoteEntry(
        path: name,
        isDirectory: relative.contains('/'),
        size: relative.contains('/') ? 0 : entry.value.length,
      );
    }
    return entries.values.toList();
  }

  @override
  Future<Uint8List> read(String path) async {
    final bytes = files[path];
    if (bytes == null) throw const RemoteStoreException('missing');
    return Uint8List.fromList(bytes);
  }

  @override
  Future<void> write(String path, List<int> bytes) async {
    onWrite?.call(path);
    files[path] = [...bytes];
    if (path == failWrite) {
      failWrite = null;
      throw const RemoteStoreException('write failed after bytes');
    }
    if (path == corruptWrite) {
      corruptWrite = null;
      files[path] = [99];
    }
  }

  @override
  Future<void> delete(String path) async {
    if (path == failDelete) throw const RemoteStoreException('delete rejected');
    deleted.add(path);
    files.remove(path);
  }

  @override
  Future<void> testConnection() async {}
}
