import 'dart:io';

import 'package:path/path.dart' as p;

const appStorageDirectories = ['cache', 'backups', 'downloads', 'logs', 'data'];

class AppPaths {
  AppPaths(String root) : defaultRoot = p.normalize(p.absolute(root));

  factory AppPaths.platform() {
    final base =
        Platform.environment['LOCALAPPDATA'] ??
        Platform.environment['HOME'] ??
        Directory.current.path;
    return AppPaths(p.join(base, 'FlSteamLua'));
  }

  final String defaultRoot;
  String? _basePath;

  String get root => _basePath ?? defaultRoot;

  String storageLocation(String name) => p.join(root, name);

  void configureBasePath(String? basePath) {
    final value = basePath?.trim();
    if (value == null || value.isEmpty) {
      _basePath = null;
      return;
    }
    if (!p.isAbsolute(value)) {
      throw ArgumentError.value(basePath, 'basePath', 'Expected absolute path');
    }
    _basePath = p.normalize(value);
  }

  String file(String relative) => p.join(root, p.normalize(relative));

  Directory directory(String relative) => Directory(file(relative));

  Future<void> initialize() async {
    await Directory(root).create(recursive: true);
    for (final name in appStorageDirectories) {
      await Directory(storageLocation(name)).create(recursive: true);
    }
  }
}
