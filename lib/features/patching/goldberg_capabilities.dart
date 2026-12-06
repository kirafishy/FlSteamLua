import 'goldberg_game_settings.dart';
import 'offline_patch_config.dart';
import 'patch_ini.dart';

/// The features exposed by the installed patch mode. Regular is the product's
/// single-player preset; it does not imply that every regular Goldberg binary
/// lacks networking support.
class GoldbergCapabilities {
  const GoldbergCapabilities.all() : singlePlayer = false;

  const GoldbergCapabilities.fromBuild(OfflinePatchBuild build)
    : singlePlayer = build == OfflinePatchBuild.regular;

  final bool singlePlayer;

  bool supportsCategory(GoldbergSettingsCategory category) =>
      !singlePlayer ||
      (category != GoldbergSettingsCategory.network &&
          category != GoldbergSettingsCategory.overlay);

  bool supportsField(String path, String section, String key) {
    if (!singlePlayer) return true;
    final normalizedSection = section.toLowerCase();
    if (path.toLowerCase() == 'configs.overlay.ini' ||
        normalizedSection.startsWith('overlay::')) {
      return false;
    }
    return !_singlePlayerLockedFields.contains((
      normalizedSection,
      key.toLowerCase(),
    ));
  }

  /// Rejects edits to locked values before the storage boundary writes any
  /// file. Existing values remain intact when unrelated fields are saved.
  void validateDocument(GoldbergSettingsDocument document) {
    if (!singlePlayer || !document.isDirty) return;
    if (!supportsCategory(document.category)) {
      throw GoldbergUnsupportedFeatureException(document.path);
    }
    if (document.format != GoldbergSettingsFormat.ini) return;
    final original = _lockedValues(document.path, document.originalText);
    final updated = _lockedValues(document.path, document.rawText);
    for (final identity in {...original.keys, ...updated.keys}) {
      if (original[identity] != updated[identity] ||
          original.containsKey(identity) != updated.containsKey(identity)) {
        throw GoldbergUnsupportedFeatureException(
          document.path,
          section: identity.$1,
          key: identity.$2,
        );
      }
    }
  }

  Map<(String, String), String> _lockedValues(String path, String rawText) => {
    for (final entry in readPatchIniEntries(rawText))
      if (!supportsField(path, entry.section, entry.key))
        (entry.section.toLowerCase(), entry.key.toLowerCase()): entry.value,
  };

  // Based on the connectivity/general comments in the installed package's
  // configs.main.EXAMPLE.ini. `offline` changes BLoggedOn semantics and HTTP
  // request capture is independent of LAN play, so both remain editable.
  static const _singlePlayerLockedFields = <(String, String)>{
    ('main::general', 'block_unknown_clients'),
    ('main::general', 'enable_voice_chat'),
    ('main::general', 'immediate_gameserver_stats'),
    ('main::general', 'matchmaking_server_list_actual_type'),
    ('main::general', 'matchmaking_server_details_via_source_query'),
    ('main::connectivity', 'disable_lan_only'),
    ('main::connectivity', 'disable_networking'),
    ('main::connectivity', 'listen_port'),
    ('main::connectivity', 'disable_sharing_stats_with_gameserver'),
    ('main::connectivity', 'disable_source_query'),
    ('main::connectivity', 'share_leaderboards_over_network'),
    ('main::connectivity', 'disable_lobby_creation'),
  };
}

class GoldbergUnsupportedFeatureException implements Exception {
  const GoldbergUnsupportedFeatureException(
    this.path, {
    this.section,
    this.key,
  });

  final String path;
  final String? section;
  final String? key;

  @override
  String toString() =>
      'GoldbergUnsupportedFeatureException($path, $section, $key)';
}
