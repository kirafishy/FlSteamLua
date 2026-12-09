import 'dart:convert';

import 'package:fl_steam_lua/l10n/localization.dart';

import 'goldberg_game_settings.dart';
import 'patch_ini.dart';
import 'v38_config_labels.dart';

enum GoldbergIniFieldKind { boolean, number, text, selection, path, list }

class GoldbergIniField {
  const GoldbergIniField({
    required this.section,
    required this.key,
    required this.label,
    required this.kind,
    required this.defaultValue,
    this.options = const [],
    this.dynamic = false,
  });

  final String section;
  final String key;
  final String label;
  final GoldbergIniFieldKind kind;
  final String defaultValue;
  final List<String> options;

  /// Example rows such as DLC IDs or app paths are not emitted by the editor
  /// for a new game, but are still parsed from an existing game document.
  final bool dynamic;

  String get identity => '$section\u0000$key';
}

class GoldbergSettingsCategoryDefinition {
  const GoldbergSettingsCategoryDefinition(this.category, this.label);

  final GoldbergSettingsCategory category;
  final String label;
}

class GoldbergJsonEntry {
  const GoldbergJsonEntry(this.key, this.value);

  final String key;
  final Object? value;
}

class GoldbergLeaderboardEntry {
  const GoldbergLeaderboardEntry({
    required this.name,
    required this.sortMethod,
    required this.displayType,
  });

  final String name;
  final int sortMethod;
  final int displayType;
}

class GoldbergKeyValueEntry {
  const GoldbergKeyValueEntry(this.key, this.value);

  final String key;
  final String value;
}

class GoldbergClanEntry {
  const GoldbergClanEntry({
    required this.id,
    required this.name,
    required this.tag,
  });

  final String id;
  final String name;
  final String tag;
}

/// Field metadata is based on the INI examples shipped in the installed
/// Goldberg package. Missing game files are presented from that package's
/// template; examples containing IDs/names are marked dynamic and omitted from
/// the default visual values for an unconfigured game.
class GoldbergSettingsSchema {
  GoldbergSettingsSchema._();

  static List<GoldbergSettingsCategoryDefinition> categories(
    AppLocalizations texts,
  ) => [
    GoldbergSettingsCategoryDefinition(
      GoldbergSettingsCategory.main,
      texts.goldbergCategoryMain,
    ),
    GoldbergSettingsCategoryDefinition(
      GoldbergSettingsCategory.user,
      texts.goldbergCategoryUser,
    ),
    GoldbergSettingsCategoryDefinition(
      GoldbergSettingsCategory.app,
      texts.goldbergCategoryApp,
    ),
    GoldbergSettingsCategoryDefinition(
      GoldbergSettingsCategory.overlay,
      texts.goldbergCategoryOverlay,
    ),
    GoldbergSettingsCategoryDefinition(
      GoldbergSettingsCategory.achievements,
      texts.goldbergCategoryAchievements,
    ),
    GoldbergSettingsCategoryDefinition(
      GoldbergSettingsCategory.stats,
      texts.goldbergCategoryStats,
    ),
    GoldbergSettingsCategoryDefinition(
      GoldbergSettingsCategory.items,
      texts.goldbergCategoryItems,
    ),
    GoldbergSettingsCategoryDefinition(
      GoldbergSettingsCategory.mods,
      texts.goldbergCategoryMods,
    ),
    GoldbergSettingsCategoryDefinition(
      GoldbergSettingsCategory.leaderboards,
      texts.goldbergCategoryLeaderboards,
    ),
    GoldbergSettingsCategoryDefinition(
      GoldbergSettingsCategory.controller,
      texts.goldbergCategoryController,
    ),
    GoldbergSettingsCategoryDefinition(
      GoldbergSettingsCategory.network,
      texts.goldbergCategoryNetwork,
    ),
    GoldbergSettingsCategoryDefinition(
      GoldbergSettingsCategory.metadata,
      texts.goldbergCategoryMetadata,
    ),
  ];

  static List<GoldbergIniField> fieldsForPath(
    String path,
    AppLocalizations texts,
  ) {
    final fields = switch (path) {
      'configs.main.ini' => _mainFields(texts),
      'configs.user.ini' => _userFields(texts),
      'configs.app.ini' => _appFields(texts),
      'configs.overlay.ini' => _overlayFields(texts),
      _ => const <GoldbergIniField>[],
    };
    return List.unmodifiable(fields);
  }

  /// Combines the package schema with the game's actual keys. Dynamic rows
  /// come from the game file, never from example values in the template.
  static List<GoldbergIniField> fieldsForDocument(
    GoldbergSettingsDocument document,
    AppLocalizations texts,
  ) {
    final schema = fieldsForPath(document.path, texts);
    final fields = <(String, String), GoldbergIniField>{
      for (final field in schema)
        if (!field.dynamic) (field.section, field.key): field,
    };
    final templateEntries = readPatchIniEntries(document.templateText);
    for (final entry in templateEntries) {
      if (_isDynamicEntry(entry.section, entry.key)) continue;
      final field = _findField(schema, entry.section, entry.key);
      final templateField =
          field ??
          GoldbergIniField(
            section: entry.section,
            key: entry.key,
            label: fieldLabel(texts, entry.section, entry.key),
            kind: GoldbergIniFieldKind.text,
            defaultValue: '',
          );
      if (_isTemplateExample(templateField, entry.value)) continue;
      fields[(templateField.section, templateField.key)] = _copyField(
        texts,
        templateField,
        defaultValue: entry.value,
      );
    }
    for (final entry in readPatchIniEntries(document.rawText)) {
      final field = _findField(schema, entry.section, entry.key);
      final identity = (entry.section, entry.key);
      fields[identity] = field == null
          ? GoldbergIniField(
              section: entry.section,
              key: entry.key,
              label: fieldLabel(texts, entry.section, entry.key),
              kind: GoldbergIniFieldKind.text,
              defaultValue: entry.value,
            )
          : _copyField(
              texts,
              field,
              section: entry.section,
              key: entry.key,
              defaultValue: entry.value,
            );
    }
    return List.unmodifiable(fields.values);
  }

  static List<String> sectionNamesForPath(
    String path,
    AppLocalizations texts,
  ) => fieldsForPath(
    path,
    texts,
  ).map((field) => field.section).toSet().toList(growable: false);

  static List<String> sectionLabels(String path, AppLocalizations texts) => [
    for (final section in fieldsForPath(
      path,
      texts,
    ).map((field) => field.section).toSet())
      sectionLabel(texts, section),
  ];

  static String sectionLabel(AppLocalizations texts, String section) =>
      switch (section.toLowerCase()) {
        '' => texts.general,
        'main::general' => texts.goldbergSectionMainGeneral,
        'main::stats' => texts.goldbergSectionMainStats,
        'main::connectivity' => texts.goldbergSectionMainConnectivity,
        'main::misc' => texts.goldbergSectionMainMisc,
        'user::general' => v38SectionLabel(texts, section),
        'user::saves' => v38SectionLabel(texts, section),
        'app::general' => v38SectionLabel(texts, section),
        'app::dlcs' => v38SectionLabel(texts, section),
        'app::controller' => v38SectionLabel(texts, section),
        'app::paths' => texts.goldbergSectionAppPaths,
        'app::cloud_save::general' => texts.goldbergSectionCloudGeneral,
        'app::cloud_save::win' => texts.goldbergSectionCloudWindows,
        'app::cloud_save::linux' => texts.goldbergSectionCloudLinux,
        'overlay::general' => texts.goldbergSectionOverlayGeneral,
        'overlay::hotkeys' => texts.goldbergSectionOverlayHotkeys,
        'overlay::appearance' => texts.goldbergSectionOverlayAppearance,
        _ => texts.goldbergNamedSection(section),
      };

  static String fieldLabel(AppLocalizations texts, String section, String key) {
    final schemaLabel = texts.goldbergConfigField(key);
    if (schemaLabel != key) return schemaLabel;
    final existing = v38FieldLabel(texts, section, key);
    if (existing != key) return existing;
    return switch ((section.toLowerCase(), key.toLowerCase())) {
      ('user::general', 'ip_country') => texts.goldbergFieldIpCountry,
      ('user::general', 'alt_steamid') => texts.goldbergFieldAltSteamId,
      ('user::general', 'alt_steamid_count') =>
        texts.goldbergFieldAltSteamIdCount,
      ('user::saves', 'saves_folder_name') =>
        texts.goldbergFieldSavesFolderName,
      ('main::connectivity', 'listen_port') => texts.listenPort,
      ('main::connectivity', 'disable_networking') => texts.disableNetworking,
      ('main::connectivity', 'offline') => texts.offlineMode,
      ('main::general', 'enable_account_avatar') =>
        texts.goldbergFieldEnableAccountAvatar,
      ('main::general', 'steam_deck') => texts.goldbergFieldSteamDeck,
      ('main::general', 'steam_hardware_type') =>
        texts.goldbergFieldSteamHardwareType,
      ('main::general', 'steam_hardware_default_config') =>
        texts.goldbergFieldSteamHardwareDefaultConfig,
      ('main::general', 'is_under_proton') => texts.goldbergFieldIsUnderProton,
      ('app::general', 'branch_name') => texts.goldbergFieldBranchName,
      ('app::general', 'is_beta_branch') => texts.goldbergFieldIsBetaBranch,
      ('app::controller', 'type') => texts.goldbergFieldControllerType,
      ('app::cloud_save::general', 'create_default_dir') =>
        texts.createCloudDirectory,
      ('app::cloud_save::general', 'create_specific_dirs') =>
        texts.goldbergFieldCreateSpecificCloudDirs,
      ('overlay::general', 'enable_experimental_overlay') =>
        texts.experimentalOverlay,
      ('overlay::hotkeys', 'key_combo') => texts.goldbergFieldOverlayHotkey,
      _ => texts.goldbergNamedSetting(key),
    };
  }

  /// Returns only fields applicable to this file. Template example rows are
  /// suppressed for a new document; real game rows and unknown keys survive.
  static Map<(String, String), String> valuesForPath(
    String path,
    String rawText,
    AppLocalizations texts, {
    bool template = false,
  }) {
    final fields = fieldsForPath(path, texts);
    final values = <(String, String), String>{
      for (final field in fields)
        if (!field.dynamic) (field.section, field.key): field.defaultValue,
    };
    for (final entry in readPatchIniEntries(rawText)) {
      final field = _findField(fields, entry.section, entry.key);
      if (template && field?.dynamic == true) continue;
      values[(entry.section, entry.key)] = entry.value;
    }
    return Map.unmodifiable(values);
  }

  /// Presents template defaults in the editor, then overlays the game's
  /// explicit values and keys. Dynamic example rows are deliberately omitted.
  static Map<(String, String), String> valuesForDocument(
    GoldbergSettingsDocument document,
    AppLocalizations texts,
  ) {
    return Map.unmodifiable(<(String, String), String>{
      for (final field in fieldsForDocument(document, texts))
        (field.section, field.key): field.defaultValue,
    });
  }

  static String setValue(
    String rawText,
    String path,
    String section,
    String key,
    String value,
    AppLocalizations texts,
  ) {
    final field = _findField(fieldsForPath(path, texts), section, key);
    final validationError = field == null ? null : _validateValue(field, value);
    if (validationError != null) throw FormatException(validationError);
    return updatePatchIniEntries(rawText, [
      PatchIniEntry(section: section, key: key, value: value),
    ]);
  }

  /// Validates edited INI at the text-edit boundary while allowing unknown
  /// options, so edits from newer package versions are preserved.
  static void validateRaw(String path, String rawText, AppLocalizations texts) {
    final metadata = fieldsForPath(path, texts);
    final clean = rawText.replaceFirst(RegExp(r'^\uFEFF'), '');
    var section = '';
    for (final line in clean.split(RegExp(r'\r\n|\n|\r'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty ||
          trimmed.startsWith('#') ||
          trimmed.startsWith(';')) {
        continue;
      }
      if (trimmed.startsWith('[')) {
        if (!trimmed.endsWith(']') ||
            trimmed.indexOf(']') != trimmed.length - 1) {
          throw const FormatException('Invalid INI section header');
        }
        section = trimmed.substring(1, trimmed.length - 1);
        continue;
      }
      final equals = line.indexOf('=');
      if (equals <= 0) throw const FormatException('Invalid INI entry');
      final key = line.substring(0, equals).trim();
      final value = line.substring(equals + 1).trim();
      if (key.isEmpty ||
          key.contains(RegExp(r'[\x00\r\n\[\]=]')) ||
          value.contains('\x00')) {
        throw const FormatException('Invalid INI field');
      }
      final field = _findField(metadata, section, key);
      if (field != null) {
        final error = _validateValue(field, value);
        if (error != null) throw FormatException(error);
      }
    }
  }

  static Object? decodeJson(String rawText) => jsonDecode(rawText);

  static Object decodeJsonForPath(String path, String rawText) {
    final value = jsonDecode(rawText);
    switch (path) {
      case 'achievements.json' || 'stats.json' || 'branches.json':
        if (value is! List) {
          throw const FormatException('Expected a JSON array');
        }
      case 'items.json' || 'default_items.json' || 'mods.json' || 'gc.json':
        if (value is! Map<String, dynamic>) {
          throw const FormatException('Expected a JSON object');
        }
      default:
        if (value is! List && value is! Map<String, dynamic>) {
          throw const FormatException('Expected a JSON array or object');
        }
    }
    return value as Object;
  }

  static String encodeJson(Object? value) =>
      '${const JsonEncoder.withIndent('  ').convert(value)}\n';

  /// Ordered editable map entries for object JSON such as items/mods/gc.
  static List<GoldbergJsonEntry> jsonMapEntries(String rawText) {
    final value = jsonDecode(rawText);
    if (value is! Map) throw const FormatException('Expected a JSON object');
    return [
      for (final entry in value.entries)
        GoldbergJsonEntry(entry.key.toString(), entry.value),
    ];
  }

  /// Indexed editable entries for array JSON such as achievements/stats/branches.
  static List<GoldbergJsonEntry> jsonArrayEntries(String rawText) {
    final value = jsonDecode(rawText);
    if (value is! List) throw const FormatException('Expected a JSON array');
    return [
      for (var index = 0; index < value.length; index++)
        GoldbergJsonEntry(index.toString(), value[index]),
    ];
  }

  /// Edits a single map value without coercing JSON value types or discarding
  /// keys unknown to the visual editor.
  static String setJsonMapValue(String rawText, String key, Object? value) {
    if (key.trim().isEmpty || key.contains(RegExp(r'[\x00\r\n]'))) {
      throw const FormatException('Invalid JSON map key');
    }
    final decoded = jsonDecode(rawText);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Expected a JSON object');
    }
    return encodeJson({...decoded, key: value});
  }

  static String deleteJsonMapKey(String rawText, String key) {
    final decoded = jsonDecode(rawText);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Expected a JSON object');
    }
    return encodeJson({...decoded}..remove(key));
  }

  static String setJsonArrayValue(String rawText, int index, Object? value) {
    final decoded = jsonDecode(rawText);
    if (decoded is! List) throw const FormatException('Expected a JSON array');
    if (index < 0 || index >= decoded.length) {
      throw RangeError.index(index, decoded);
    }
    return encodeJson([...decoded]..[index] = value);
  }

  static String addJsonArrayValue(String rawText, Object? value) {
    final decoded = jsonDecode(rawText);
    if (decoded is! List) throw const FormatException('Expected a JSON array');
    return encodeJson([...decoded, value]);
  }

  static String deleteJsonArrayValue(String rawText, int index) {
    final decoded = jsonDecode(rawText);
    if (decoded is! List) throw const FormatException('Expected a JSON array');
    if (index < 0 || index >= decoded.length) {
      throw RangeError.index(index, decoded);
    }
    return encodeJson([...decoded]..removeAt(index));
  }

  static List<String> textLines(String rawText) {
    if (rawText.isEmpty) return [];
    final lines = rawText.split(RegExp(r'\r\n|\n|\r'));
    if (lines.last.isEmpty) lines.removeLast();
    return lines;
  }

  static String encodeTextLines(Iterable<String> lines) {
    final values = lines.toList();
    if (values.any((line) => line.contains(RegExp(r'[\x00\r\n]')))) {
      throw const FormatException('Text entry must be one line');
    }
    return values.isEmpty ? '' : '${values.join('\n')}\n';
  }

  /// Goldberg leaderboard rows are `NAME=sort=display`, where sort is 0–2
  /// and display is 0–3. Comments and blank lines are kept by raw-text editing.
  static List<GoldbergLeaderboardEntry> leaderboardEntries(String rawText) {
    final entries = <GoldbergLeaderboardEntry>[];
    for (final line in textLines(rawText)) {
      final clean = line.trim();
      if (clean.isEmpty || clean.startsWith('#') || clean.startsWith(';')) {
        continue;
      }
      final parts = clean.split('=');
      if (parts.length != 3 || parts.first.trim().isEmpty) {
        throw const FormatException('Expected NAME=sort=display');
      }
      final sort = int.tryParse(parts[1].trim());
      final display = int.tryParse(parts[2].trim());
      if (sort == null ||
          sort < 0 ||
          sort > 2 ||
          display == null ||
          display < 0 ||
          display > 3) {
        throw const FormatException('Invalid leaderboard format values');
      }
      entries.add(
        GoldbergLeaderboardEntry(
          name: parts[0].trim(),
          sortMethod: sort,
          displayType: display,
        ),
      );
    }
    return List.unmodifiable(entries);
  }

  static String encodeLeaderboardEntries(
    Iterable<GoldbergLeaderboardEntry> entries,
  ) {
    final lines = <String>[];
    for (final entry in entries) {
      if (entry.name.trim().isEmpty ||
          entry.name.contains(RegExp(r'[=\r\n\x00]')) ||
          entry.sortMethod < 0 ||
          entry.sortMethod > 2 ||
          entry.displayType < 0 ||
          entry.displayType > 3) {
        throw const FormatException('Invalid leaderboard entry');
      }
      lines.add('${entry.name}=${entry.sortMethod}=${entry.displayType}');
    }
    return lines.isEmpty ? '' : '${lines.join('\n')}\n';
  }

  static List<GoldbergKeyValueEntry> keyValueEntries(String rawText) {
    final result = <GoldbergKeyValueEntry>[];
    for (final line in textLines(rawText)) {
      final clean = line.trim();
      if (clean.isEmpty || clean.startsWith('#') || clean.startsWith(';')) {
        continue;
      }
      final separator = clean.indexOf('=');
      if (separator <= 0) {
        throw const FormatException('Expected key=value');
      }
      result.add(
        GoldbergKeyValueEntry(
          clean.substring(0, separator).trim(),
          clean.substring(separator + 1).trim(),
        ),
      );
    }
    return List.unmodifiable(result);
  }

  static String encodeKeyValueEntries(Iterable<GoldbergKeyValueEntry> entries) {
    final result = <String>[];
    for (final entry in entries) {
      if (entry.key.trim().isEmpty ||
          entry.key.contains(RegExp(r'[=\r\n\x00]')) ||
          entry.value.contains(RegExp(r'[\r\n\x00]'))) {
        throw const FormatException('Invalid key/value entry');
      }
      result.add('${entry.key}=${entry.value}');
    }
    return encodeTextLines(result);
  }

  static List<GoldbergClanEntry> clanEntries(String rawText) {
    final result = <GoldbergClanEntry>[];
    for (final line in textLines(rawText)) {
      if (line.trim().isEmpty || line.trimLeft().startsWith('#')) continue;
      final parts = line.split(RegExp(r'\t+'));
      if (parts.length != 3 || !RegExp(r'^\d+$').hasMatch(parts.first)) {
        throw const FormatException(
          'Expected ID, name and tag separated by tabs',
        );
      }
      result.add(
        GoldbergClanEntry(id: parts[0], name: parts[1], tag: parts[2]),
      );
    }
    return List.unmodifiable(result);
  }

  static String encodeClanEntries(Iterable<GoldbergClanEntry> entries) {
    final result = <String>[];
    for (final entry in entries) {
      if (!RegExp(r'^\d+$').hasMatch(entry.id) ||
          entry.name.contains(RegExp(r'[\r\n\t\x00]')) ||
          entry.tag.contains(RegExp(r'[\r\n\t\x00]'))) {
        throw const FormatException('Invalid clan entry');
      }
      result.add('${entry.id}\t\t${entry.name}\t\t${entry.tag}');
    }
    return encodeTextLines(result);
  }

  static List<GoldbergIniField> _mainFields(AppLocalizations t) => [
    _bool(t, 'main::general', 'new_app_ticket', '1'),
    _bool(t, 'main::general', 'gc_token', '1'),
    _bool(t, 'main::general', 'block_unknown_clients', '0'),
    _bool(t, 'main::general', 'steam_deck', '0'),
    _select(t, 'main::general', 'steam_hardware_type', '0', const [
      '0',
      '1',
      '2',
      '3',
    ]),
    _select(t, 'main::general', 'steam_hardware_default_config', '0', const [
      '0',
      '1',
      '2',
      '3',
      '4',
      '5',
      '6',
      '7',
    ]),
    _bool(t, 'main::general', 'is_under_proton', '0'),
    _bool(t, 'main::general', 'enable_account_avatar', '0'),
    _bool(t, 'main::general', 'enable_voice_chat', '0'),
    _bool(t, 'main::general', 'immediate_gameserver_stats', '0'),
    _bool(t, 'main::general', 'matchmaking_server_list_actual_type', '0'),
    _bool(
      t,
      'main::general',
      'matchmaking_server_details_via_source_query',
      '0',
    ),
    _path(t, 'main::general', 'crash_printer_location', ''),
    _bool(t, 'main::stats', 'disable_leaderboards_create_unknown', '0'),
    _bool(t, 'main::stats', 'allow_unknown_stats', '0'),
    _bool(t, 'main::stats', 'stat_achievement_progress_functionality', '1'),
    _bool(t, 'main::stats', 'save_only_higher_stat_achievement_progress', '1'),
    _number(t, 'main::stats', 'paginated_achievements_icons', '10'),
    _bool(t, 'main::stats', 'record_playtime', '0'),
    _bool(t, 'main::stats', 'pause_total_when_unfocused', '0'),
    _bool(t, 'main::stats', 'pause_session_when_unfocused', '0'),
    _bool(t, 'main::connectivity', 'disable_lan_only', '0'),
    _bool(t, 'main::connectivity', 'disable_networking', '0'),
    _number(t, 'main::connectivity', 'listen_port', '47584'),
    _bool(t, 'main::connectivity', 'offline', '0'),
    _bool(
      t,
      'main::connectivity',
      'disable_sharing_stats_with_gameserver',
      '0',
    ),
    _bool(t, 'main::connectivity', 'disable_source_query', '0'),
    _bool(t, 'main::connectivity', 'share_leaderboards_over_network', '0'),
    _bool(t, 'main::connectivity', 'disable_lobby_creation', '0'),
    _bool(t, 'main::connectivity', 'download_steamhttp_requests', '0'),
    _bool(t, 'main::misc', 'achievements_bypass', '0'),
    _bool(t, 'main::misc', 'force_steamhttp_success', '0'),
    _bool(t, 'main::misc', 'disable_steamoverlaygameid_env_var', '0'),
    _bool(t, 'main::misc', 'enable_steam_preowned_ids', '0'),
    _path(t, 'main::misc', 'steam_game_stats_reports_dir', ''),
    _bool(t, 'main::misc', 'free_weekend', '0'),
    _bool(t, 'main::misc', 'use_32bit_inventory_item_ids', '0'),
  ];

  static List<GoldbergIniField> _userFields(AppLocalizations t) => [
    _text(t, 'user::general', 'account_name', ''),
    _text(t, 'user::general', 'account_steamid', ''),
    _select(t, 'user::general', 'language', 'english', const [
      'arabic',
      'bulgarian',
      'schinese',
      'tchinese',
      'czech',
      'danish',
      'dutch',
      'english',
      'finnish',
      'french',
      'german',
      'greek',
      'hungarian',
      'italian',
      'japanese',
      'koreana',
      'norwegian',
      'polish',
      'portuguese',
      'brazilian',
      'romanian',
      'russian',
      'spanish',
      'latam',
      'swedish',
      'thai',
      'turkish',
      'ukrainian',
      'vietnamese',
    ]),
    _text(t, 'user::general', 'ip_country', 'US'),
    _text(t, 'user::general', 'ticket', ''),
    _text(t, 'user::general', 'alt_steamid', ''),
    _number(t, 'user::general', 'alt_steamid_count', ''),
    _path(t, 'user::saves', 'local_save_path', ''),
    _text(t, 'user::saves', 'saves_folder_name', 'GSE Saves'),
  ];

  static List<GoldbergIniField> _appFields(AppLocalizations t) => [
    _bool(t, 'app::general', 'is_beta_branch', '0'),
    _text(t, 'app::general', 'branch_name', 'public'),
    _bool(t, 'app::dlcs', 'unlock_all', '0'),
    _text(t, 'app::dlcs', '1234', '', dynamic: true),
    _bool(t, 'app::controller', 'steam_input', '0'),
    _select(t, 'app::controller', 'type', 'XBOX360', const [
      'XBOX360',
      'XBOXONE',
      'PS3',
      'PS4',
      'PS5',
      'SWITCH',
    ]),
    _text(t, 'app::paths', '556760', '', dynamic: true),
    _bool(t, 'app::cloud_save::general', 'create_default_dir', '0'),
    _bool(t, 'app::cloud_save::general', 'create_specific_dirs', '0'),
    _path(t, 'app::cloud_save::win', 'dir1', '', dynamic: true),
    _path(t, 'app::cloud_save::linux', 'dir1', '', dynamic: true),
  ];

  static List<GoldbergIniField> _overlayFields(AppLocalizations t) => [
    _bool(t, 'overlay::general', 'enable_experimental_overlay', '0'),
    _number(t, 'overlay::general', 'hook_delay_sec', '0'),
    _number(t, 'overlay::general', 'renderer_detector_timeout_sec', '15'),
    _bool(t, 'overlay::general', 'disable_achievement_notification', '0'),
    _bool(t, 'overlay::general', 'disable_friend_notification', '0'),
    _bool(t, 'overlay::general', 'disable_achievement_progress', '1'),
    _bool(t, 'overlay::general', 'disable_warning_any', '0'),
    _bool(t, 'overlay::general', 'disable_warning_bad_appid', '0'),
    _bool(t, 'overlay::general', 'disable_warning_local_save', '0'),
    _bool(t, 'overlay::general', 'upload_achievements_icons_to_gpu', '1'),
    _number(t, 'overlay::general', 'fps_averaging_window', '10'),
    _bool(t, 'overlay::general', 'overlay_always_show_user_info', '0'),
    _bool(t, 'overlay::general', 'overlay_always_show_fps', '0'),
    _bool(t, 'overlay::general', 'overlay_always_show_frametime', '0'),
    _bool(t, 'overlay::general', 'overlay_always_show_playtime', '0'),
    _bool(t, 'overlay::general', 'enable_screenshot', '1'),
    for (final key in [
      'show_button_user_info',
      'show_button_achievements',
      'show_button_test_achievement',
      'show_button_copy_id',
      'show_button_screenshots',
      'show_button_history',
      'show_button_settings',
      'show_checkbox_fps',
      'show_checkbox_frametime',
      'show_checkbox_playtime',
    ])
      _bool(t, 'overlay::general', key, '1'),
    _text(t, 'overlay::hotkeys', 'key_combo', 'shift + tab'),
    _text(t, 'overlay::hotkeys', 'screenshot_combo', 'f12'),
    _text(t, 'overlay::appearance', 'Font_Override', 'Roboto-Medium.ttf'),
    _text(t, 'overlay::appearance', 'Font_Override_Achievement_Title', ''),
    _text(
      t,
      'overlay::appearance',
      'Font_Override_Achievement_Description',
      '',
    ),
    _number(t, 'overlay::appearance', 'Font_Size', '20.0'),
    _number(t, 'overlay::appearance', 'Font_Size_FPS', '0.0'),
    _number(t, 'overlay::appearance', 'Font_Size_Achievement_Title', '0.0'),
    _number(
      t,
      'overlay::appearance',
      'Font_Size_Achievement_Description',
      '0.0',
    ),
    _bool(t, 'overlay::appearance', 'Font_Achievement_Title_Bold', '0'),
    _number(t, 'overlay::appearance', 'Icon_Size', '64.0'),
    _number(t, 'overlay::appearance', 'Font_Glyph_Extra_Spacing_x', '1.0'),
    _number(t, 'overlay::appearance', 'Font_Glyph_Extra_Spacing_y', '0.0'),
    _number(t, 'overlay::appearance', 'Notification_R', '0.12'),
    _number(t, 'overlay::appearance', 'Notification_G', '0.14'),
    _number(t, 'overlay::appearance', 'Notification_B', '0.21'),
    _number(t, 'overlay::appearance', 'Notification_A', '1.0'),
    _number(t, 'overlay::appearance', 'Notification_Rounding', '10.0'),
    _number(t, 'overlay::appearance', 'Notification_Margin_x', '5.0'),
    _number(t, 'overlay::appearance', 'Notification_Margin_y', '5.0'),
    _number(t, 'overlay::appearance', 'Notification_Animation', '0.35'),
    _number(t, 'overlay::appearance', 'Notification_Duration_Progress', '6.0'),
    _number(
      t,
      'overlay::appearance',
      'Notification_Duration_Achievement',
      '7.0',
    ),
    _number(
      t,
      'overlay::appearance',
      'Notification_Duration_Invitation',
      '8.0',
    ),
    _number(t, 'overlay::appearance', 'Notification_Duration_Chat', '4.0'),
    _number(
      t,
      'overlay::appearance',
      'Notification_Duration_Screenshot',
      '1.0',
    ),
    _number(t, 'overlay::appearance', 'Achievement_Notification_Delay', '0'),
    _text(
      t,
      'overlay::appearance',
      'Achievement_Unlock_Datetime_Format',
      '%Y/%m/%d - %H:%M:%S',
    ),
    _text(
      t,
      'overlay::appearance',
      'Screenshot_Datetime_Format',
      '%Y/%m/%d - %H:%M:%S',
    ),
    _bool(t, 'overlay::appearance', 'Show_Notification_History', '0'),
    _bool(t, 'overlay::appearance', 'Show_Achievement_List', '0'),
    _bool(t, 'overlay::appearance', 'Unlocked_Expanded', '1'),
    _bool(t, 'overlay::appearance', 'Locked_Expanded', '0'),
    _bool(t, 'overlay::appearance', 'Show_Playtime_In_User_Info', '0'),
    _number(t, 'overlay::appearance', 'Background_R', '0.12'),
    _number(t, 'overlay::appearance', 'Background_G', '0.11'),
    _number(t, 'overlay::appearance', 'Background_B', '0.11'),
    _number(t, 'overlay::appearance', 'Background_A', '0.55'),
    _number(t, 'overlay::appearance', 'Element_R', '0.30'),
    _number(t, 'overlay::appearance', 'Element_G', '0.32'),
    _number(t, 'overlay::appearance', 'Element_B', '0.40'),
    _number(t, 'overlay::appearance', 'Element_A', '1.0'),
    _number(t, 'overlay::appearance', 'ElementHovered_R', '0.278'),
    _number(t, 'overlay::appearance', 'ElementHovered_G', '0.393'),
    _number(t, 'overlay::appearance', 'ElementHovered_B', '0.602'),
    _number(t, 'overlay::appearance', 'ElementHovered_A', '1.0'),
    for (final key in [
      'ElementActive_R',
      'ElementActive_G',
      'ElementActive_B',
      'ElementActive_A',
    ])
      _number(t, 'overlay::appearance', key, '-1.0'),
    _select(t, 'overlay::appearance', 'PosAchievement', 'bot_right', const [
      'top_left',
      'top_center',
      'top_right',
      'bot_left',
      'bot_center',
      'bot_right',
    ]),
    _select(t, 'overlay::appearance', 'PosInvitation', 'top_right', const [
      'top_left',
      'top_center',
      'top_right',
      'bot_left',
      'bot_center',
      'bot_right',
    ]),
    _select(t, 'overlay::appearance', 'PosChatMsg', 'top_center', const [
      'top_left',
      'top_center',
      'top_right',
      'bot_left',
      'bot_center',
      'bot_right',
    ]),
    _number(t, 'overlay::appearance', 'Stats_Background_R', '0.0'),
    _number(t, 'overlay::appearance', 'Stats_Background_G', '0.0'),
    _number(t, 'overlay::appearance', 'Stats_Background_B', '0.0'),
    _number(t, 'overlay::appearance', 'Stats_Background_A', '0.6'),
    _number(t, 'overlay::appearance', 'Stats_Text_R', '0.8'),
    _number(t, 'overlay::appearance', 'Stats_Text_G', '0.7'),
    _number(t, 'overlay::appearance', 'Stats_Text_B', '0.0'),
    _number(t, 'overlay::appearance', 'Stats_Text_A', '1.0'),
    _number(t, 'overlay::appearance', 'Stats_Pos_x', '0.0'),
    _number(t, 'overlay::appearance', 'Stats_Pos_y', '0.0'),
  ];

  static GoldbergIniField _bool(
    AppLocalizations t,
    String section,
    String key,
    String value, {
    bool dynamic = false,
  }) => GoldbergIniField(
    section: section,
    key: key,
    label: fieldLabel(t, section, key),
    kind: GoldbergIniFieldKind.boolean,
    defaultValue: value,
    options: const ['0', '1'],
    dynamic: dynamic,
  );

  static GoldbergIniField _number(
    AppLocalizations t,
    String section,
    String key,
    String value, {
    bool dynamic = false,
  }) => GoldbergIniField(
    section: section,
    key: key,
    label: fieldLabel(t, section, key),
    kind: GoldbergIniFieldKind.number,
    defaultValue: value,
    dynamic: dynamic,
  );

  static GoldbergIniField _text(
    AppLocalizations t,
    String section,
    String key,
    String value, {
    bool dynamic = false,
  }) => GoldbergIniField(
    section: section,
    key: key,
    label: fieldLabel(t, section, key),
    kind: GoldbergIniFieldKind.text,
    defaultValue: value,
    dynamic: dynamic,
  );

  static GoldbergIniField _path(
    AppLocalizations t,
    String section,
    String key,
    String value, {
    bool dynamic = false,
  }) => GoldbergIniField(
    section: section,
    key: key,
    label: fieldLabel(t, section, key),
    kind: GoldbergIniFieldKind.path,
    defaultValue: value,
    dynamic: dynamic,
  );

  static GoldbergIniField _select(
    AppLocalizations t,
    String section,
    String key,
    String value,
    List<String> options, {
    bool dynamic = false,
  }) => GoldbergIniField(
    section: section,
    key: key,
    label: fieldLabel(t, section, key),
    kind: GoldbergIniFieldKind.selection,
    defaultValue: value,
    options: options,
    dynamic: dynamic,
  );

  static GoldbergIniField? _findField(
    List<GoldbergIniField> fields,
    String section,
    String key,
  ) {
    for (final field in fields) {
      if (field.section.toLowerCase() == section.toLowerCase() &&
          (field.key == key || (field.dynamic && _isDynamicKey(field, key)))) {
        return field;
      }
    }
    return null;
  }

  static GoldbergIniField _copyField(
    AppLocalizations texts,
    GoldbergIniField field, {
    String? section,
    String? key,
    String? defaultValue,
  }) => GoldbergIniField(
    section: section ?? field.section,
    key: key ?? field.key,
    label: fieldLabel(texts, section ?? field.section, key ?? field.key),
    kind: field.kind,
    defaultValue: defaultValue ?? field.defaultValue,
    options: field.options,
    dynamic: field.dynamic,
  );

  static bool _isDynamicKey(GoldbergIniField field, String key) =>
      _isDynamicEntry(field.section, key);

  static bool _isDynamicEntry(String section, String key) =>
      switch (section.toLowerCase()) {
        'app::dlcs' || 'app::paths' => RegExp(r'^\d+$').hasMatch(key),
        'app::cloud_save::win' || 'app::cloud_save::linux' => RegExp(
          r'^dir\d+$',
          caseSensitive: false,
        ).hasMatch(key),
        _ => false,
      };

  static bool _isTemplateExample(GoldbergIniField field, String value) {
    if (field.dynamic) return true;
    return switch ((
      field.section.toLowerCase(),
      field.key.toLowerCase(),
      value,
    )) {
      ('user::general', 'account_name', 'gse orca') ||
      ('user::general', 'account_steamid', '76561197960287930') ||
      (
        'main::general',
        'crash_printer_location',
        './path/relative/to/dll/crashes.txt',
      ) ||
      (
        'main::misc',
        'steam_game_stats_reports_dir',
        './path/relative/to/dll/',
      ) ||
      ('user::saves', 'local_save_path', './path/relative/to/dll') => true,
      _ => false,
    };
  }

  static String? _validateValue(GoldbergIniField field, String value) {
    if (value.contains(RegExp(r'[\x00\r\n]'))) {
      return 'Invalid line value';
    }
    switch (field.kind) {
      case GoldbergIniFieldKind.boolean:
        if (!const ['0', '1'].contains(value)) return 'Expected 0 or 1';
      case GoldbergIniFieldKind.number:
        if (value.isNotEmpty && (num.tryParse(value)?.isFinite != true)) {
          return 'Expected a finite number';
        }
      case GoldbergIniFieldKind.selection:
        if (!field.options.contains(value)) {
          return 'Value is not an available option';
        }
      case GoldbergIniFieldKind.text ||
          GoldbergIniFieldKind.path ||
          GoldbergIniFieldKind.list:
        break;
    }
    if (field.section == 'main::connectivity' && field.key == 'listen_port') {
      final port = int.tryParse(value);
      if (port == null || port < 0 || port > 65535) {
        return 'Port must be between 0 and 65535';
      }
    }
    return null;
  }
}
