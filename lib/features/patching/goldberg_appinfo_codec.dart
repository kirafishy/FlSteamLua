import 'dart:convert';

import 'package:path/path.dart' as p;

import '../steam_protocol/app_info.dart';
import 'goldberg_local_context.dart';

/// Converts actual Steam AppInfo records into Goldberg metadata documents.
/// These documents contain no template examples or deployment preferences.
abstract final class GoldbergAppInfoCodec {
  static Set<int> dlcIds(SteamAppInfo info) {
    final ids = <int>{for (final id in info.dlcAppIds) ?_uint32(id)};
    final listed = _object(info.data['extended'])['listofdlc'];
    if (listed is String) {
      for (final value in listed.split(',')) {
        if (_uint32(value.trim()) case final id?) ids.add(id);
      }
    }
    for (final entry in _object(info.data['depots']).entries) {
      if (_uint32(entry.key) == null || entry.value is! Map) continue;
      if (_uint32(_object(entry.value)['dlcappid']) case final id?) ids.add(id);
    }
    ids.remove(info.appId);
    return (ids.toList()..sort()).toSet();
  }

  /// Returns POSIX paths relative to `steam_settings`, with UTF-8 text values.
  /// The DLC fragment intentionally omits `unlock_all`, which is a user choice.
  static Map<String, String> appFiles(
    SteamAppInfo info, {
    required Map<int, String> dlcNames,
  }) {
    final files = <String, String>{};
    final dlcs = <String>[];
    for (final id in dlcIds(info)) {
      final name = dlcNames[id];
      if (name == null || name.trim().isEmpty) continue;
      if (_lineControls.hasMatch(name)) {
        throw const FormatException('DLC names must fit on one INI line');
      }
      dlcs.add('$id=$name');
    }
    if (dlcs.isNotEmpty) {
      files['configs.app.ini'] = '[app::dlcs]\n${dlcs.join('\n')}\n';
    }

    final supported = _object(
      _object(info.data['common'])['supported_languages'],
    );
    final languages = <String>[];
    for (final entry in supported.entries) {
      final language = entry.key;
      if (language is String &&
          _languageCode.hasMatch(language) &&
          !_lineControls.hasMatch(language) &&
          _boolean(_object(entry.value)['supported']) == true) {
        languages.add(language);
      }
    }
    if (languages.isNotEmpty) {
      files['supported_languages.txt'] = '${languages.join('\n')}\n';
    }

    final depotData = _object(info.data['depots']);
    final depots = <int>{
      for (final entry in depotData.entries)
        if (entry.value is Map) ?_uint32(entry.key),
    }.toList()..sort();
    if (depots.isNotEmpty) {
      files['depots.txt'] = '${depots.join('\n')}\n';
    }

    final branches = _branches(info);
    if (branches.isNotEmpty) {
      files['branches.json'] = _encode(branches);
    }
    return files;
  }

  /// Adapts explicit local facts into missing configuration values.
  static Map<String, String> localFiles(
    GoldbergLocalContext context,
    GoldbergLocalData data, {
    SteamAppInfo? app,
  }) {
    final files = <String, String>{};
    final application = <String>[];
    final branch = data.branch;
    if (branch != null) {
      _lineValue(branch);
      application.addAll([
        '[app::general]',
        'branch_name=$branch',
        'is_beta_branch=${branch == 'public' ? 0 : 1}',
      ]);
      final branches = app == null ? <Map<String, Object?>>[] : _branches(app);
      var installed = branches
          .where((item) => item['name'] == branch)
          .firstOrNull;
      if (installed == null) {
        installed = {'name': branch};
        branches.add(installed);
      }
      if (data.buildId case final build?) {
        if (installed['build_id'] != build) installed.remove('time_updated');
        installed['build_id'] = build;
      }
      files['branches.json'] = _encode(branches);
    }
    if (data.applicationPaths.isNotEmpty) {
      application.add('[app::paths]');
      final ids = data.applicationPaths.keys.toList()..sort();
      for (final id in ids) {
        final path = p.relative(
          data.applicationPaths[id]!,
          from: context.gameDirectory,
        );
        _lineValue(path);
        application.add('$id=$path');
      }
    }
    if (application.isNotEmpty) {
      files['configs.app.ini'] = '${application.join('\n')}\n';
    }

    final user = <String>[];
    final accountName = context.accountName;
    if (accountName != null && accountName.trim().isNotEmpty) {
      _lineValue(accountName);
      user.add('account_name=$accountName');
    }
    final steamId = context.steamId;
    if (steamId != null && steamId.isNotEmpty) {
      final number = BigInt.tryParse(steamId);
      if (_nonDigit.hasMatch(steamId) ||
          number == null ||
          number <= BigInt.zero ||
          number > _uint64Max) {
        throw const FormatException('Invalid local SteamID64');
      }
      user.add('account_steamid=$steamId');
    }
    final language = data.language;
    if (language != null && language.isNotEmpty) {
      if (!_languageCode.hasMatch(language)) {
        throw const FormatException('Invalid local Steam language');
      }
      user.add('language=$language');
      files['supported_languages.txt'] = '$language\n';
    }
    if (user.isNotEmpty) {
      files['configs.user.ini'] = '[user::general]\n${user.join('\n')}\n';
    }
    return files;
  }

  static List<Map<String, Object?>> _branches(SteamAppInfo info) {
    final depotData = _object(info.data['depots']);
    final branches = <Map<String, Object?>>[];
    for (final entry in _object(depotData['branches']).entries) {
      final name = entry.key;
      if (name is! String || name.isEmpty || entry.value is! Map) continue;
      final data = _object(entry.value);
      final branch = <String, Object?>{'name': name};
      if (data['description'] case final String description) {
        branch['description'] = description;
      }
      if (_boolean(data['pwdrequired']) case final protected?) {
        branch['protected'] = protected;
      }
      if (_uint32(data['buildid'], allowZero: true) case final build?) {
        branch['build_id'] = build;
      }
      if (_uint32(data['timeupdated'], allowZero: true) case final time?) {
        branch['time_updated'] = time;
      }
      branches.add(branch);
    }
    return branches;
  }

  static void _lineValue(String value) {
    if (_lineControls.hasMatch(value)) {
      throw const FormatException(
        'A local configuration value must fit on one line',
      );
    }
  }

  static String _encode(Object value) =>
      '${const JsonEncoder.withIndent('  ').convert(value)}\n';

  /// PublishedFileIDs for the default branch, ordered by controller preference.
  static List<BigInt> controllerReferences(SteamAppInfo info) {
    final details = _object(
      _object(info.data['config'])['steamcontrollerconfigdetails'],
    );
    final references = <BigInt>{};
    for (final type in _controllerTypes) {
      for (final entry in details.entries) {
        final record = _object(entry.value);
        final controller = record['controller_type'];
        final branches = record['enabled_branches'];
        if (controller is! String ||
            controller.toLowerCase() != type ||
            branches is! String ||
            !branches
                .split(',')
                .any((branch) => branch.trim().toLowerCase() == 'default')) {
          continue;
        }
        final key = entry.key;
        if (key is! String || key.isEmpty || _nonDigit.hasMatch(key)) continue;
        final id = BigInt.tryParse(key);
        if (id != null && id > BigInt.zero && id <= _uint64Max) {
          references.add(id);
        }
      }
    }
    return references.toList(growable: false);
  }

  static const _controllerTypes = [
    'controller_xbox360',
    'controller_xboxone',
    'controller_steamcontroller_gordon',
    'controller_ps4',
    'controller_ps5',
    'controller_switch_pro',
    'controller_neptune',
  ];
  static final _uint64Max = (BigInt.one << 64) - BigInt.one;
  static final _nonDigit = RegExp(r'[^0-9]');
  static final _languageCode = RegExp(r'^[a-z][a-z0-9_]*$');
  static final _lineControls = RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]');

  static Map<Object?, Object?> _object(Object? value) =>
      value is Map ? value : const <Object?, Object?>{};

  static int? _uint32(Object? value, {bool allowZero = false}) {
    final int? number;
    if (value is int) {
      number = value;
    } else if (value is String &&
        value.isNotEmpty &&
        !_nonDigit.hasMatch(value)) {
      number = int.tryParse(value);
    } else {
      return null;
    }
    return number != null &&
            number >= (allowZero ? 0 : 1) &&
            number <= 0xffffffff
        ? number
        : null;
  }

  static bool? _boolean(Object? value) => switch (value) {
    bool() => value,
    0 => false,
    1 => true,
    String() => switch (value.toLowerCase()) {
      'true' || '1' => true,
      'false' || '0' => false,
      _ => null,
    },
    _ => null,
  };
}
