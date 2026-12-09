import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../core/download_manager.dart';
import '../../core/settings_store.dart';
import '../../core/task_center.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import '../network/network_preferences.dart';
import '../steam_protocol/app_info.dart';

enum ShortcutIconIssue { missing, invalid }

class ShortcutIconCandidate {
  ShortcutIconCandidate._(
    this.path,
    this.appId,
    this.iconPath,
    this.reason,
    this._bytes,
  );
  final String path;
  String get name => p.basenameWithoutExtension(path);
  final int appId;
  final String? iconPath;
  final ShortcutIconIssue reason;
  final Uint8List _bytes;
}

class ShortcutIconScan {
  const ShortcutIconScan({
    required this.directory,
    required this.items,
    required this.skipped,
  });
  final String directory;
  final List<ShortcutIconCandidate> items;
  final int skipped;
}

class ShortcutIconRepairResult {
  const ShortcutIconRepairResult({
    required this.repaired,
    required this.failed,
    this.refreshError,
  });
  final List<String> repaired;
  final Map<String, String> failed;
  final Object? refreshError;
}

class ShortcutIconService {
  static int _temporarySequence = 0;
  ShortcutIconService({
    required this.settings,
    required this.appInfoReader,
    http.Client? client,
    Future<String> Function()? desktopResolver,
    Future<void> Function()? refreshIcons,
  }) : _client = client ?? NetworkHttpClient(settings: settings),
       _ownsClient = client == null,
       _desktopResolver = desktopResolver ?? _desktop,
       _refreshIcons = refreshIcons ?? _refreshShell;

  final SettingsStore settings;
  final Future<SteamAppInfo> Function(int) appInfoReader;
  final http.Client _client;
  final bool _ownsClient;
  final Future<String> Function() _desktopResolver;
  final Future<void> Function() _refreshIcons;
  AppLocalizations get _texts => localizationsFor(settings.language);

  void dispose() {
    if (_ownsClient) _client.close();
  }

  Future<void> refreshIcons() => _refreshIcons();

  Future<ShortcutIconScan> scan({
    String? directory,
    TaskContext? context,
  }) async {
    final input = directory?.trim();
    final source = p.normalize(
      p.absolute(
        input == null || input.isEmpty ? await _desktopResolver() : input,
      ),
    );
    if (!await Directory(source).exists()) {
      throw StateError(_texts.shortcutIconInvalidSource);
    }
    final items = <ShortcutIconCandidate>[];
    var skipped = 0;
    await for (final entity in Directory(
      source,
    ).list(recursive: true, followLinks: false)) {
      context?.checkCancelled();
      if (entity is! File || p.extension(entity.path).toLowerCase() != '.url') {
        continue;
      }
      if (await entity.length() > 1024 * 1024) {
        skipped++;
        continue;
      }
      final bytes = await entity.readAsBytes();
      final document = _ShortcutDocument.decode(bytes);
      if (document == null) {
        skipped++;
        continue;
      }
      final appId = _steamAppId(document.value('URL'));
      if (appId == null) {
        skipped++;
        continue;
      }
      final rawIcon = document.value('IconFile');
      final icon = rawIcon == null || rawIcon.trim().isEmpty
          ? null
          : _iconPath(rawIcon, p.dirname(entity.path));
      final issue = await _issue(icon, document.value('IconIndex'));
      if (issue == null) {
        skipped++;
        continue;
      }
      items.add(
        ShortcutIconCandidate._(entity.path, appId, icon, issue, bytes),
      );
    }
    items.sort((a, b) => a.path.compareTo(b.path));
    return ShortcutIconScan(
      directory: source,
      items: List.unmodifiable(items),
      skipped: skipped,
    );
  }

  Future<ShortcutIconRepairResult> repair(
    List<ShortcutIconCandidate> selected, {
    TaskContext? context,
  }) async {
    final root = settings.steamPath.trim();
    if (root.isEmpty ||
        !p.isAbsolute(root) ||
        !await File(p.join(root, 'steam.exe')).exists()) {
      throw StateError(_texts.shortcutIconInvalidSteamPath);
    }
    final canonicalRoot = await Directory(root).resolveSymbolicLinks();
    final destination = p.join(canonicalRoot, 'steam', 'games');
    for (final path in [p.join(canonicalRoot, 'steam'), destination]) {
      if (await FileSystemEntity.type(path, followLinks: false) ==
          FileSystemEntityType.link) {
        throw StateError(_texts.shortcutIconInvalidSteamPath);
      }
    }
    final repaired = <String>[];
    final failed = <String, String>{};
    final icons = <int, String>{};
    final downloads = DownloadManager(_client);
    for (final item in selected) {
      context?.checkCancelled();
      try {
        final shortcut = File(item.path);
        if (await FileSystemEntity.type(item.path, followLinks: false) !=
                FileSystemEntityType.file ||
            !listEquals(await shortcut.readAsBytes(), item._bytes)) {
          throw StateError(_texts.shortcutIconChanged);
        }
        var iconPath = icons[item.appId];
        if (iconPath == null) {
          final info = await appInfoReader(item.appId);
          context?.checkCancelled();
          final common = info.data['common'];
          final hash = common is Map ? common['clienticon'] : null;
          if (hash is! String || !RegExp(r'^[0-9a-fA-F]{40}$').hasMatch(hash)) {
            throw StateError(_texts.shortcutIconMetadataMissing);
          }
          iconPath = p.join(destination, '${hash.toLowerCase()}.ico');
          if (await FileSystemEntity.type(iconPath, followLinks: false) ==
              FileSystemEntityType.link) {
            throw StateError(_texts.shortcutIconInvalidSteamPath);
          }
          if (!await _validIcoFile(File(iconPath))) {
            final uri = Uri.https(
              'cdn.cloudflare.steamstatic.com',
              '/steamcommunity/public/images/apps/${item.appId}/${hash.toLowerCase()}.ico',
            );
            await downloads.file(
              uri,
              File(iconPath),
              task: context,
              maxBytes: 8 * 1024 * 1024,
              label: item.name,
              verify: _validIcoFile,
            );
          }
          icons[item.appId] = iconPath;
        }
        context?.checkCancelled();
        if (!listEquals(await shortcut.readAsBytes(), item._bytes)) {
          throw StateError(_texts.shortcutIconChanged);
        }
        final document = _ShortcutDocument.decode(item._bytes)!;
        final output = document.withIcon(iconPath);
        if (!listEquals(output, item._bytes)) {
          final temporary = File(
            '${shortcut.path}.flsteamlua-icon-$pid-${_temporarySequence++}.tmp',
          );
          await temporary.create(exclusive: true);
          try {
            await temporary.writeAsBytes(output, flush: true);
            await temporary.rename(shortcut.path);
          } finally {
            if (await temporary.exists()) await temporary.delete();
          }
        }
        repaired.add(item.path);
      } on TaskCancelled {
        rethrow;
      } catch (error) {
        failed[item.path] = error.toString();
      }
    }
    Object? refreshError;
    if (repaired.isNotEmpty) {
      try {
        await _refreshIcons();
      } catch (error) {
        refreshError = error;
      }
    }
    return ShortcutIconRepairResult(
      repaired: List.unmodifiable(repaired),
      failed: Map.unmodifiable(failed),
      refreshError: refreshError,
    );
  }

  static Future<String> _desktop() async {
    final result = await Process.run('powershell.exe', const [
      '-NoProfile',
      '-NonInteractive',
      '-WindowStyle',
      'Hidden',
      '-Command',
      r"[Console]::OutputEncoding = [Text.UTF8Encoding]::new(); [Environment]::GetFolderPath('Desktop')",
    ], stdoutEncoding: utf8);
    if (result.exitCode != 0) {
      throw ProcessException(
        'powershell.exe',
        const [],
        '${result.stderr}',
        result.exitCode,
      );
    }
    return '${result.stdout}'.trim();
  }

  static Future<void> _refreshShell() async {
    final result = await Process.run('ie4uinit.exe', const ['-show']);
    if (result.exitCode != 0) {
      throw ProcessException(
        'ie4uinit.exe',
        const ['-show'],
        '${result.stderr}',
        result.exitCode,
      );
    }
  }
}

int? _steamAppId(String? value) {
  final match = RegExp(
    r'^steam://(?:rungameid|run)/(\d+)(?:[/?].*)?$',
    caseSensitive: false,
  ).firstMatch(value?.trim() ?? '');
  final id = int.tryParse(match?[1] ?? '');
  return id != null && id > 0 && id <= 0xffffffff ? id : null;
}

String _iconPath(String raw, String directory) {
  var value = raw.trim();
  if (value.startsWith('"') && value.endsWith('"')) {
    value = value.substring(1, value.length - 1);
  }
  value = value.replaceAllMapped(
    RegExp(r'%([^%]+)%'),
    (match) =>
        Platform.environment.entries
            .where((e) => e.key.toLowerCase() == match[1]!.toLowerCase())
            .firstOrNull
            ?.value ??
        match[0]!,
  );
  return p.isAbsolute(value)
      ? p.normalize(value)
      : p.normalize(p.join(directory, value));
}

Future<ShortcutIconIssue?> _issue(String? path, String? index) async {
  if (path == null || !await File(path).exists()) {
    return ShortcutIconIssue.missing;
  }
  if (p.extension(path).toLowerCase() == '.ico') {
    if (index != null && int.tryParse(index.trim()) != 0 ||
        !await _validIcoFile(File(path))) {
      return ShortcutIconIssue.invalid;
    }
    return null;
  }
  return {'.exe', '.dll'}.contains(p.extension(path).toLowerCase())
      ? null
      : ShortcutIconIssue.invalid;
}

Future<bool> _validIcoFile(File file) async {
  if (!await file.exists()) return false;
  final size = await file.length();
  if (size < 22 || size > 8 * 1024 * 1024) return false;
  final bytes = await file.readAsBytes();
  final data = ByteData.sublistView(bytes);
  if (data.getUint16(0, Endian.little) != 0 ||
      data.getUint16(2, Endian.little) != 1) {
    return false;
  }
  final count = data.getUint16(4, Endian.little);
  if (count == 0 || 6 + count * 16 > size) return false;
  for (var i = 0; i < count; i++) {
    final entry = 6 + i * 16;
    final length = data.getUint32(entry + 8, Endian.little),
        offset = data.getUint32(entry + 12, Endian.little);
    if (length < 8 || offset < 6 + count * 16 || offset + length > size) {
      return false;
    }
    final png = listEquals(bytes.sublist(offset, offset + 8), const [
      137,
      80,
      78,
      71,
      13,
      10,
      26,
      10,
    ]);
    if (!png && (length < 40 || data.getUint32(offset, Endian.little) < 40)) {
      return false;
    }
  }
  return true;
}

class _ShortcutDocument {
  _ShortcutDocument(this.text, this.encoding, this.bom);
  final String text;
  final String encoding;
  final bool bom;
  static _ShortcutDocument? decode(Uint8List bytes) {
    try {
      if (bytes.length >= 2 &&
          (bytes[0] == 255 && bytes[1] == 254 ||
              bytes[0] == 254 && bytes[1] == 255)) {
        if (bytes.length.isOdd) return null;
        final endian = bytes[0] == 255 ? Endian.little : Endian.big;
        final data = ByteData.sublistView(bytes);
        return _ShortcutDocument(
          String.fromCharCodes([
            for (var i = 2; i < bytes.length; i += 2) data.getUint16(i, endian),
          ]),
          endian == Endian.little ? 'le' : 'be',
          true,
        );
      }
      final bom =
          bytes.length >= 3 &&
          bytes[0] == 239 &&
          bytes[1] == 187 &&
          bytes[2] == 191;
      try {
        return _ShortcutDocument(
          utf8.decode(bom ? bytes.sublist(3) : bytes),
          'utf8',
          bom,
        );
      } on FormatException {
        final text = systemEncoding.decode(bytes);
        return listEquals(systemEncoding.encode(text), bytes)
            ? _ShortcutDocument(text, 'system', false)
            : null;
      }
    } on FormatException {
      return null;
    }
  }

  String? value(String key) {
    var section = false;
    for (final line in const LineSplitter().convert(text)) {
      final clean = line.trim();
      if (clean.startsWith('[')) {
        section = clean.toLowerCase() == '[internetshortcut]';
        continue;
      }
      if (!section || clean.startsWith(';') || clean.startsWith('#')) continue;
      final split = line.indexOf('=');
      if (split >= 0 &&
          line.substring(0, split).trim().toLowerCase() == key.toLowerCase()) {
        return line.substring(split + 1).trim();
      }
    }
    return null;
  }

  Uint8List withIcon(String icon) {
    final newline = text.contains('\r\n') ? '\r\n' : '\n';
    final lines = text.split(newline);
    var section = false, foundFile = false, foundIndex = false;
    final result = <String>[];
    void appendMissing() {
      if (!foundFile) result.add('IconFile=$icon');
      if (!foundIndex) result.add('IconIndex=0');
    }

    for (final line in lines) {
      final clean = line.trim();
      if (clean.startsWith('[')) {
        if (section) appendMissing();
        section = clean.toLowerCase() == '[internetshortcut]';
      }
      final split = line.indexOf('=');
      final key = split >= 0
          ? line.substring(0, split).trim().toLowerCase()
          : '';
      if (section && key == 'iconfile') {
        result.add('${line.substring(0, split + 1)}$icon');
        foundFile = true;
      } else if (section && key == 'iconindex') {
        result.add('${line.substring(0, split + 1)}0');
        foundIndex = true;
      } else {
        result.add(line);
      }
    }
    if (section) {
      if (result.lastOrNull == '') {
        result.removeLast();
        appendMissing();
        result.add('');
      } else {
        appendMissing();
      }
    }
    final output = result.join(newline);
    if (encoding == 'utf8') {
      return Uint8List.fromList([
        if (bom) ...[239, 187, 191],
        ...utf8.encode(output),
      ]);
    }
    if (encoding == 'system') {
      return Uint8List.fromList(systemEncoding.encode(output));
    }
    final endian = encoding == 'le' ? Endian.little : Endian.big;
    final bytes = Uint8List(2 + output.length * 2);
    final data = ByteData.sublistView(bytes)..setUint16(0, 0xfeff, endian);
    for (var i = 0; i < output.length; i++) {
      data.setUint16(2 + i * 2, output.codeUnitAt(i), endian);
    }
    return bytes;
  }
}
