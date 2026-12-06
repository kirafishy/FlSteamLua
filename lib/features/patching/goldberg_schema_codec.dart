import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../achievements/binary_stats_schema.dart';

/// Converts game definitions into Goldberg configuration, without player state.
abstract final class GoldbergSchemaCodec {
  static Map<String, String> fromBinarySchema(
    BinaryStatsSchema schema,
    int appId, {
    String language = 'english',
  }) {
    if (schema.root['$appId'] is! Map<String, dynamic>) {
      throw const FormatException('Steam stats schema belongs to another game');
    }
    return _definitionFiles(
      schema.achievementDefinitions(appId).values,
      schema.stats(appId).values.whereType<Map<String, dynamic>>(),
      appId: appId,
      language: language,
    );
  }

  /// Converts GetSchemaForGame's response when it contains usable definitions.
  /// Web stats without a declared type are omitted instead of guessing `int`.
  static Map<String, String> fromWebSchema(
    Map<String, dynamic> schema, {
    String language = 'english',
  }) {
    final game = schema['game'];
    if (game is! Map<String, dynamic>) return const {};
    final available = game['availableGameStats'];
    if (available is! Map<String, dynamic>) return const {};
    final achievements = available['achievements'];
    final stats = available['stats'];
    return _definitionFiles(
      achievements is List
          ? achievements.whereType<Map<String, dynamic>>()
          : const [],
      stats is List ? stats.whereType<Map<String, dynamic>>() : const [],
      language: language,
    );
  }

  /// Converts an item-definition archive array or a keyed `items.json` object.
  /// Each initial quantity is one; no personal inventory is accepted or read.
  static Map<String, String> inventoryFiles(Object? itemDefinitions) {
    if (itemDefinitions == null) return const {};
    final items = <String, Map<String, String>>{};

    void add(Object? value, {String? dictionaryId}) {
      if (value is! Map<String, dynamic>) {
        throw const FormatException('An item definition must be an object');
      }
      final id = _itemId(dictionaryId ?? value['itemdefid']);
      if (dictionaryId != null &&
          value.containsKey('itemdefid') &&
          _itemId(value['itemdefid']) != id) {
        throw const FormatException(
          'Item definition ID does not match its key',
        );
      }
      if (items.containsKey(id)) {
        throw const FormatException('Duplicate item definition ID');
      }
      items[id] = {
        for (final entry in value.entries)
          entry.key: _itemProperty(entry.value),
      };
    }

    if (itemDefinitions is List) {
      for (final value in itemDefinitions) {
        add(value);
      }
    } else if (itemDefinitions is Map<String, dynamic>) {
      for (final entry in itemDefinitions.entries) {
        add(entry.value, dictionaryId: entry.key);
      }
    } else {
      throw const FormatException(
        'Item definitions must be an array or object',
      );
    }
    if (items.isEmpty) return const {};
    return {
      'items.json': _encode(items),
      'default_items.json': _encode({for (final id in items.keys) id: 1}),
    };
  }

  /// Reads only the game's shared schema cache, never its user stats cache.
  static Future<BinaryStatsSchema?> readCachedSchema(
    String steamPath,
    int appId,
  ) async {
    if (steamPath.trim().isEmpty || appId <= 0 || appId > 0xffffffff) {
      throw ArgumentError('A Steam path and a valid AppID are required');
    }
    final file = File(
      p.join(steamPath, 'appcache', 'stats', 'UserGameStatsSchema_$appId.bin'),
    );
    if (!await file.exists()) return null;
    final schema = BinaryStatsSchema.decode(await file.readAsBytes());
    if (schema.root['$appId'] is! Map<String, dynamic>) {
      throw const FormatException('Steam stats schema belongs to another game');
    }
    return schema;
  }

  static Map<String, String> _definitionFiles(
    Iterable<Map<String, dynamic>> achievementDefinitions,
    Iterable<Map<String, dynamic>> statDefinitions, {
    int? appId,
    required String language,
  }) {
    final achievements = <Map<String, Object?>>[];
    final achievementNames = <String>{};
    for (final definition in achievementDefinitions) {
      final name = definition['name'];
      if (name is! String || name.isEmpty) continue;
      if (!achievementNames.add(name)) {
        throw const FormatException('Duplicate achievement name');
      }
      final display = definition['display'];
      final info = display is Map<String, dynamic>
          ? display
          : const <String, dynamic>{};
      final progress = definition['progress'];
      achievements.add({
        'description': BinaryStatsSchema.localized(
          info['desc'] ?? definition['description'],
          language,
          '',
        ),
        'displayName': BinaryStatsSchema.localized(
          info['name'] ?? definition['displayName'],
          language,
          name,
        ),
        'hidden': _hidden(info['hidden'] ?? definition['hidden']),
        'icon': _icon(appId, info['icon'] ?? definition['icon']),
        'icongray': _icon(
          appId,
          info['icon_gray'] ?? definition['icongray'] ?? definition['iconGray'],
        ),
        'name': name,
        // Preserve the schema's progress expression, not a player's progress.
        if (progress is Map<String, dynamic> && progress.isNotEmpty)
          'progress': progress,
      });
    }

    final stats = <Map<String, String>>[];
    final statNames = <String>{};
    for (final definition in statDefinitions) {
      final type = _statType(definition['type_int'] ?? definition['type']);
      final name = definition['name'];
      if (type == null || name is! String || name.isEmpty) continue;
      if (!statNames.add(name)) {
        throw const FormatException('Duplicate statistic name');
      }
      stats.add({
        'name': name,
        'type': type,
        'default': _statDefault(
          definition['default'] ?? definition['defaultvalue'] ?? 0,
          type,
        ),
        // Steam's schema global/aggregated flags are not global stat values.
        // Omit the aggregate value so Goldberg uses its own zero default.
      });
    }
    return {
      if (achievements.isNotEmpty) 'achievements.json': _encode(achievements),
      if (stats.isNotEmpty) 'stats.json': _encode(stats),
    };
  }

  static String? _statType(Object? value) => switch ('$value'.toLowerCase()) {
    '1' || 'int' || 'integer' => 'int',
    '2' || 'float' => 'float',
    '3' || 'avgrate' || 'averagerate' => 'avgrate',
    _ => null,
  };

  static String _statDefault(Object? value, String type) {
    final text = value.toString();
    final number = value is num ? value : num.tryParse(text);
    if (number == null ||
        !number.isFinite ||
        (type == 'int' && number != number.truncateToDouble())) {
      throw const FormatException('Invalid statistic definition default');
    }
    return type == 'int' ? number.toInt().toString() : text;
  }

  static int _hidden(Object? value) => switch (value) {
    true => 1,
    false || null => 0,
    num() => value == 0 ? 0 : 1,
    String() => (int.tryParse(value) ?? 0) == 0 ? 0 : 1,
    _ => 0,
  };

  static String _icon(int? appId, Object? value) {
    if (value is! String || value.isEmpty) return '';
    final uri = Uri.tryParse(value);
    if (uri == null || uri.userInfo.isNotEmpty) return '';
    if (uri.hasScheme) {
      return uri.scheme == 'https' && uri.host.isNotEmpty ? value : '';
    }
    if (appId == null || uri.hasAuthority) return '';
    return BinaryStatsSchema.iconUrl(appId, value)!;
  }

  static String _itemId(Object? value) {
    final text = value is String || value is int ? value.toString() : '';
    if (!RegExp(r'^[1-9][0-9]*$').hasMatch(text)) {
      throw const FormatException(
        'Item definition ID must be positive decimal',
      );
    }
    return text;
  }

  static String _itemProperty(Object? value) {
    if (value is String) return value;
    try {
      return jsonEncode(value);
    } on JsonUnsupportedObjectError {
      throw const FormatException('Invalid item definition property');
    }
  }

  static String _encode(Object value) {
    try {
      return '${const JsonEncoder.withIndent('  ').convert(value)}\n';
    } on JsonUnsupportedObjectError {
      throw const FormatException('Invalid game definition JSON');
    }
  }
}
