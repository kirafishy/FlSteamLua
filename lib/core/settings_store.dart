import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'app_release.dart';
import 'app_paths.dart';
import 'release_repository.dart';

class SettingsStore extends ChangeNotifier {
  SettingsStore(this.paths);
  final AppPaths paths;
  Map<String, dynamic> _values = {};
  Future<void> _writes = Future.value();

  String get steamPath => get<String>('steamPath', '');
  bool get quickStartDismissed => get<bool>('quickStartDismissed', false);
  Set<String> get hiddenDashboardPanels => get<List<Object?>>(
    'hiddenDashboardPanels',
    const [],
  ).whereType<String>().toSet();
  String get language => get<String>('language', 'zh');
  String get theme => get<String>('theme', 'system');
  bool get pureBlack => get<bool>('themePureBlack', false);
  bool get themeFollowSystem => get<bool>('themeFollowSystem', true);
  int get themeSeed => get<int>('themeSeed', 0xff007aff);
  List<int> get themeColors {
    final value = _values['themeColors'];
    if (value is! List) return const [];
    return value.whereType<num>().map((color) => color.toInt()).toList();
  }

  String get colorStyle => get<String>('themeColorStyle', 'vivid');
  bool get sidebarFloating => get<bool>('sidebarFloating', false);
  bool get sidebarBlur => get<bool>('sidebarBlur', false);
  String get tabAnimation => get<String>('tabAnimation', 'fade');
  String get liquidGlass => get<String>('liquidGlass', 'ultra');
  String? get fontFamily {
    final value = get<String>('fontFamily', '');
    return value.isEmpty ? null : value;
  }

  bool get textScaleEnabled => get<bool>('textScaleEnabled', false);
  double get textScale => get<double>('textScale', 1);
  bool get sidebarExpanded => get<bool>('sidebarExpanded', false);
  bool get rememberLastTab => get<bool>('rememberLastTab', false);
  String get lastTab => get<String>('lastTab', '');
  bool get minimizeToTray => get<bool>('minimizeToTray', true);
  bool get appLogCaptureEnabled => get<bool>('appLogCaptureEnabled', true);
  bool get autoCheckKernelUpdate => get<bool>('autoCheckKernelUpdate', true);
  bool get lanTransferEnabled => get<bool>('lanTransferEnabled', false);
  RepositoryHost get appUpdateSource =>
      get<String>('appUpdateSource', 'gitee') == 'github'
      ? RepositoryHost.github
      : RepositoryHost.gitee;
  String get releaseRepository => appUpdateSource == RepositoryHost.gitee
      ? appGiteeRepository
      : appRepository;

  String get storageBasePath => get<String>('storageBasePath', '');

  File get _file => File(p.join(paths.defaultRoot, 'settings.json'));

  T get<T>(String key, T fallback) =>
      _values[key] is T ? _values[key] as T : fallback;

  Future<void> load() async {
    final file = _file;
    if (await file.exists()) {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Invalid application settings');
      }
      final basePath = decoded['storageBasePath'];
      if (basePath != null &&
          (basePath is! String ||
              basePath.isNotEmpty && !p.isAbsolute(basePath))) {
        throw const FormatException('Invalid storage base path');
      }
      _values = decoded;
    }
    notifyListeners();
  }

  Future<void> set(String key, Object? value) => _writeValue(key, () => value);

  // Only the next launch consumes this value. Navigation updates its own UI.
  Future<void> saveLastTab(String tab) =>
      _writeValue('lastTab', () => tab, notify: false);

  Future<void> toggleDashboardPanel(String id) =>
      _writeValue('hiddenDashboardPanels', () {
        final hidden = hiddenDashboardPanels;
        if (!hidden.remove(id)) hidden.add(id);
        return hidden.toList();
      });

  Future<void> _writeValue(
    String key,
    Object? Function() value, {
    bool notify = true,
  }) {
    final write = _writes.then((_) async {
      final updated = {..._values, key: value()}..remove('storageLocations');
      await Directory(paths.defaultRoot).create(recursive: true);
      final temp = File(p.join(paths.defaultRoot, 'settings.json.tmp'));
      await temp.writeAsString(
        const JsonEncoder.withIndent('  ').convert(updated),
        flush: true,
      );
      await temp.rename(_file.path);
      _values = updated;
      if (notify) notifyListeners();
    });
    _writes = write.catchError((Object _) {});
    return write;
  }

  Future<void> flush() => _writes;

  Future<void> setStorageBasePath(String? path) {
    final value = path?.trim() ?? '';
    if (value.isNotEmpty && !p.isAbsolute(value)) {
      throw ArgumentError.value(path, 'path', 'Expected absolute path');
    }
    final normalized = value.isEmpty ? '' : p.normalize(value);
    return set(
      'storageBasePath',
      normalized.isEmpty || p.equals(normalized, paths.defaultRoot)
          ? ''
          : normalized,
    );
  }
}
