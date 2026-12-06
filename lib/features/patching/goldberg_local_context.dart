import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../core/game_entry.dart';
import '../../core/task_center.dart';
import '../library/kv1.dart';
import 'steam_api_interface_codec.dart';

/// Local choices and catalogue facts available to definition generation.
class GoldbergLocalContext {
  const GoldbergLocalContext({
    required this.gameDirectory,
    this.applicationDirectory,
    this.games = const [],
    this.accountName,
    this.steamId,
    this.language,
  });

  /// The parent of the particular `steam_settings` directory being edited.
  final String gameDirectory;
  final String? applicationDirectory;
  final List<GameEntry> games;
  final String? accountName;
  final String? steamId;
  final String? language;
}

class GoldbergLocalData {
  const GoldbergLocalData({
    this.buildId,
    this.branch,
    this.language,
    this.applicationPaths = const {},
    this.interfaces = const [],
    this.configurationUnavailable = false,
    this.interfacesUnavailable = false,
  });

  final int? buildId;
  final String? branch;
  final String? language;
  final Map<int, String> applicationPaths;
  final List<String> interfaces;
  final bool configurationUnavailable;
  final bool interfacesUnavailable;
}

/// Reads matching installation facts and the original API DLLs beside a draft.
abstract final class GoldbergLocalReader {
  static Future<GoldbergLocalData> read(
    int appId,
    GoldbergLocalContext context, {
    Set<int> relatedAppIds = const {},
    TaskContext? task,
  }) async {
    task?.checkCancelled();
    final directory = await _directory(context.gameDirectory);
    task?.checkCancelled();
    final paths = <int, String>{};
    var configurationUnavailable = false;
    ({GameEntry game, String root})? selected;
    for (final game in context.games) {
      if (game.appId != appId ||
          !game.isInstalled ||
          game.installPath == null) {
        continue;
      }
      task?.checkCancelled();
      try {
        final root = await _directory(game.installPath!);
        if (_contains(root, directory) &&
            (selected == null || root.length > selected.root.length)) {
          selected = (game: game, root: root);
        }
      } on TaskCancelled {
        rethrow;
      } on Exception {
        configurationUnavailable = true;
      }
    }
    if (selected != null) paths[appId] = selected.root;
    if (selected == null && context.applicationDirectory != null) {
      task?.checkCancelled();
      try {
        final root = await _directory(context.applicationDirectory!);
        if (_contains(root, directory)) {
          paths[appId] = root;
        } else {
          configurationUnavailable = true;
        }
      } on TaskCancelled {
        rethrow;
      } on Exception {
        configurationUnavailable = true;
      }
    }

    task?.checkCancelled();
    for (final game in context.games) {
      if (game.appId == appId ||
          !relatedAppIds.contains(game.appId) ||
          !game.isInstalled ||
          game.installPath == null) {
        continue;
      }
      task?.checkCancelled();
      try {
        final root = await _directory(game.installPath!);
        if (!_same(root, paths[appId] ?? directory)) {
          paths.putIfAbsent(game.appId, () => root);
        }
      } on TaskCancelled {
        rethrow;
      } on Exception {
        // A catalogue entry alone does not prove an installed DLC directory.
      }
    }

    int? buildId;
    String? branch;
    var language = _nonEmpty(context.language);
    if (selected != null && selected.game.libraryPath != null) {
      task?.checkCancelled();
      try {
        final library = await _directory(selected.game.libraryPath!);
        final manifest = File(
          p.join(library, 'steamapps', 'appmanifest_$appId.acf'),
        );
        if (await manifest.exists()) {
          final parsed = Kv1.parse(await manifest.readAsString(encoding: utf8));
          final state = _object(_value(parsed, 'AppState'));
          if (_uint32(_value(state, 'appid')) != appId) {
            throw const FormatException('Steam manifest AppID does not match');
          }
          final installName = _nonEmpty(_value(state, 'installdir'));
          if (installName == null || p.windows.isAbsolute(installName)) {
            throw const FormatException(
              'Steam manifest has no relative install directory',
            );
          }
          final common = await _directory(
            p.join(library, 'steamapps', 'common'),
          );
          final install = p.normalize(p.join(common, installName));
          if (!_contains(common, install) ||
              !_same(await _directory(install), selected.root)) {
            throw const FormatException(
              'Steam manifest install directory does not match',
            );
          }
          final installedBuild = _uint32(_value(state, 'buildid'));
          if (installedBuild == null) {
            throw const FormatException('Steam manifest has no valid Build ID');
          }
          final mounted = _object(_value(state, 'MountedConfig'));
          final user = _object(_value(state, 'UserConfig'));
          final installedBranch = _nonEmpty(_value(mounted, 'BetaKey'));
          final installedLanguage =
              language ??
              _nonEmpty(_value(user, 'language')) ??
              _nonEmpty(_value(mounted, 'language'));
          task?.checkCancelled();
          buildId = installedBuild;
          branch = installedBranch;
          language = installedLanguage;
        }
      } on TaskCancelled {
        rethrow;
      } on Exception {
        configurationUnavailable = true;
      }
    }

    task?.checkCancelled();
    final interfaces = <String>{};
    final versions = <String, String>{};
    var interfacesUnavailable = false;
    var conflictingInterfaces = false;
    for (final (name, architecture) in [
      ('steam_api.dll.bak', 0x14c),
      ('steam_api64.dll.bak', 0x8664),
    ]) {
      task?.checkCancelled();
      try {
        final file = File(p.join(directory, name));
        if (!await file.exists()) continue;
        final bytes = await file.readAsBytes();
        if (_peMachine(bytes) != architecture) {
          throw const FormatException(
            'Original Steam API DLL is not a matching PE',
          );
        }
        final extracted = SteamApiInterfaceCodec.extract(bytes);
        if (extracted.isEmpty) {
          interfacesUnavailable = true;
        }
        for (final interface in extracted) {
          final versioned = _interfaceVersion.firstMatch(interface);
          if (versioned != null) {
            final prefix = versioned[1]!.toLowerCase();
            final previous = versions[prefix];
            if (previous != null && previous != versioned[2]) {
              conflictingInterfaces = true;
            }
            versions[prefix] = versioned[2]!;
          }
          interfaces.add(interface);
        }
      } on TaskCancelled {
        rethrow;
      } on Exception {
        interfacesUnavailable = true;
      }
    }
    task?.checkCancelled();
    if (conflictingInterfaces) interfaces.clear();
    final sortedInterfaces = interfaces.toList()..sort();
    return GoldbergLocalData(
      buildId: buildId,
      branch: branch,
      language: language,
      applicationPaths: Map.unmodifiable(paths),
      interfaces: List.unmodifiable(sortedInterfaces),
      configurationUnavailable: configurationUnavailable,
      interfacesUnavailable: interfacesUnavailable || conflictingInterfaces,
    );
  }

  static final _interfaceVersion = RegExp(r'^(.*\D)([0-9]{3})$');

  static Future<String> _directory(String path) async {
    if (!p.isAbsolute(path)) {
      throw const FormatException('Directory must be absolute');
    }
    final directory = Directory(path);
    if (!await directory.exists()) {
      throw FileSystemException('Directory does not exist', path);
    }
    return p.normalize(await directory.resolveSymbolicLinks());
  }

  static bool _same(String left, String right) => p.windows.equals(left, right);

  static bool _contains(String parent, String path) =>
      _same(parent, path) || p.windows.isWithin(parent, path);

  static Object? _value(Map<dynamic, dynamic> values, String key) => values
      .entries
      .where((entry) => '${entry.key}'.toLowerCase() == key.toLowerCase())
      .firstOrNull
      ?.value;

  static Map<dynamic, dynamic> _object(Object? value) =>
      value is Map ? value : const {};

  static String? _nonEmpty(Object? value) {
    if (value is! String || value.trim().isEmpty) return null;
    if (RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]').hasMatch(value)) {
      throw const FormatException('Steam manifest text must fit on one line');
    }
    return value.trim();
  }

  static int? _uint32(Object? value) {
    if (value is! String || !RegExp(r'^[0-9]+$').hasMatch(value)) return null;
    final number = int.tryParse(value);
    return number != null && number >= 0 && number <= 0xffffffff
        ? number
        : null;
  }

  static int? _peMachine(Uint8List bytes) {
    if (bytes.length < 64 || bytes[0] != 0x4d || bytes[1] != 0x5a) return null;
    final header = ByteData.sublistView(bytes);
    final offset = header.getUint32(0x3c, Endian.little);
    if (offset < 64 ||
        offset > bytes.length - 24 ||
        header.getUint32(offset, Endian.little) != 0x4550) {
      return null;
    }
    return header.getUint16(offset + 4, Endian.little);
  }
}
