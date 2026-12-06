import '../../ui/localization.dart';
import 'goldberg_game_settings.dart';
import 'goldberg_settings_schema.dart';

/// Localized help for one document. Examples are display-only protocol text.
class GoldbergDocumentHelp {
  const GoldbergDocumentHelp({
    required this.title,
    required this.summary,
    required this.format,
    required this.example,
  });

  final String title;
  final String summary;
  final String format;
  final String example;
}

/// Names describe the game feature; paths can remain secondary metadata.
String goldbergDocumentLabel(AppLocalizations texts, String path) =>
    texts.goldbergDocumentName(_documentId(path));

GoldbergDocumentHelp goldbergDocumentHelp(
  AppLocalizations texts,
  GoldbergSettingsDocument document,
) {
  final id = _documentId(document.path);
  final formatId = switch (document.format) {
    GoldbergSettingsFormat.ini => 'ini',
    GoldbergSettingsFormat.json => _examples.containsKey(id) ? id : 'json',
    GoldbergSettingsFormat.text =>
      id == 'game_controls' || id == 'menu_controls' || id == 'controller'
          ? 'controller'
          : id,
  };
  return GoldbergDocumentHelp(
    title: goldbergDocumentLabel(texts, document.path),
    summary: texts.goldbergDocumentSummary(id),
    format: texts.goldbergDocumentFormat(formatId),
    example: _examples[id] ?? '',
  );
}

/// Paraphrases the comments shipped with the installed Goldberg examples.
/// Unknown keys deliberately have no inferred explanation.
String? goldbergFieldHelp(
  AppLocalizations texts,
  GoldbergSettingsDocument document,
  GoldbergIniField field,
) {
  final section = field.section.toLowerCase();
  final key = field.key.toLowerCase();
  final known = GoldbergSettingsSchema.fieldsForPath(document.path, texts);
  final declared = known.any(
    (item) =>
        item.section.toLowerCase() == section && item.key.toLowerCase() == key,
  );
  final String? helpId;
  if (section == 'app::dlcs' && RegExp(r'^\d+$').hasMatch(key)) {
    helpId = 'dlc_entry';
  } else if (section == 'app::paths' && RegExp(r'^\d+$').hasMatch(key)) {
    helpId = 'app_path';
  } else if ((section == 'app::cloud_save::win' ||
          section == 'app::cloud_save::linux') &&
      RegExp(r'^dir\d+$').hasMatch(key)) {
    helpId = 'cloud_path';
  } else if (!declared) {
    return null;
  } else if (section == 'app::controller' && key == 'type') {
    helpId = 'controller_type';
  } else if (section == 'overlay::general' &&
      (key.startsWith('show_button_') || key.startsWith('show_checkbox_'))) {
    helpId = 'overlay_button';
  } else if (section == 'overlay::appearance') {
    helpId = switch (key) {
      'font_override' ||
      'font_override_achievement_title' ||
      'font_override_achievement_description' => 'font_file',
      'font_size' => 'font_size',
      'font_size_fps' ||
      'font_size_achievement_title' ||
      'font_size_achievement_description' => 'independent_font_size',
      'font_glyph_extra_spacing_x' ||
      'font_glyph_extra_spacing_y' => 'glyph_spacing',
      'notification_rounding' => 'notification_rounding',
      'notification_margin_x' ||
      'notification_margin_y' => 'notification_margin',
      'notification_animation' => 'notification_animation',
      'achievement_unlock_datetime_format' ||
      'screenshot_datetime_format' => 'datetime_format',
      'posachievement' ||
      'posinvitation' ||
      'poschatmsg' => 'notification_position',
      _ when key.startsWith('notification_duration_') =>
        'notification_duration',
      _ when key.startsWith('elementactive_') => 'active_color',
      _
          when RegExp(
            r'^(notification|background|element|elementhovered|stats_background|stats_text)_[rgba]$',
          ).hasMatch(key) =>
        'color',
      _ when _directHelpKeys.contains(key) => key,
      _ => null,
    };
  } else {
    helpId = _directHelpKeys.contains(key) ? key : null;
  }
  return helpId == null ? null : texts.goldbergFieldDescription(helpId);
}

String _documentId(String path) => switch (path) {
  'configs.main.ini' => 'main',
  'configs.user.ini' => 'user',
  'configs.app.ini' => 'app',
  'configs.overlay.ini' => 'overlay',
  'achievements.json' => 'achievements',
  'stats.json' => 'stats',
  'items.json' => 'items',
  'default_items.json' => 'default_items',
  'leaderboards.txt' => 'leaderboards',
  'mods.json' => 'mods',
  'branches.json' => 'branches',
  'gc.json' => 'gc',
  'custom_broadcasts.txt' => 'broadcasts',
  'auto_accept_invite.txt' => 'invites',
  'depots.txt' => 'depots',
  'installed_app_ids.txt' => 'installed_apps',
  'purchased_keys.txt' => 'keys',
  'subscribed_groups.txt' => 'groups',
  'subscribed_groups_clans.txt' => 'clans',
  'supported_languages.txt' => 'languages',
  'steam_appid.txt' => 'appid',
  'steam_interfaces.txt' => 'interfaces',
  'controller/InGameControls.txt' => 'game_controls',
  'controller/MenuControls.txt' => 'menu_controls',
  _ when path.startsWith('controller/') => 'controller',
  _ => 'other',
};

const _directHelpKeys = <String>{
  'new_app_ticket',
  'gc_token',
  'block_unknown_clients',
  'steam_deck',
  'steam_hardware_type',
  'steam_hardware_default_config',
  'is_under_proton',
  'enable_account_avatar',
  'enable_voice_chat',
  'immediate_gameserver_stats',
  'matchmaking_server_list_actual_type',
  'matchmaking_server_details_via_source_query',
  'crash_printer_location',
  'disable_leaderboards_create_unknown',
  'allow_unknown_stats',
  'stat_achievement_progress_functionality',
  'save_only_higher_stat_achievement_progress',
  'paginated_achievements_icons',
  'record_playtime',
  'pause_total_when_unfocused',
  'pause_session_when_unfocused',
  'disable_lan_only',
  'disable_networking',
  'listen_port',
  'offline',
  'disable_sharing_stats_with_gameserver',
  'disable_source_query',
  'share_leaderboards_over_network',
  'disable_lobby_creation',
  'download_steamhttp_requests',
  'achievements_bypass',
  'force_steamhttp_success',
  'disable_steamoverlaygameid_env_var',
  'enable_steam_preowned_ids',
  'steam_game_stats_reports_dir',
  'free_weekend',
  'use_32bit_inventory_item_ids',
  'account_name',
  'account_steamid',
  'ticket',
  'alt_steamid',
  'alt_steamid_count',
  'language',
  'ip_country',
  'local_save_path',
  'saves_folder_name',
  'is_beta_branch',
  'branch_name',
  'unlock_all',
  'steam_input',
  'create_default_dir',
  'create_specific_dirs',
  'enable_experimental_overlay',
  'hook_delay_sec',
  'renderer_detector_timeout_sec',
  'disable_achievement_notification',
  'disable_friend_notification',
  'disable_achievement_progress',
  'disable_warning_any',
  'disable_warning_bad_appid',
  'disable_warning_local_save',
  'upload_achievements_icons_to_gpu',
  'fps_averaging_window',
  'overlay_always_show_user_info',
  'overlay_always_show_fps',
  'overlay_always_show_frametime',
  'overlay_always_show_playtime',
  'enable_screenshot',
  'key_combo',
  'screenshot_combo',
  'font_achievement_title_bold',
  'icon_size',
  'achievement_notification_delay',
  'show_notification_history',
  'show_achievement_list',
  'unlocked_expanded',
  'locked_expanded',
  'show_playtime_in_user_info',
  'stats_pos_x',
  'stats_pos_y',
};

// Representative protocol samples, never applied to a game by this adapter.
const _examples = <String, String>{
  "main": "[main::connectivity]\nlisten_port=47584\noffline=1\n",
  "user":
      "[user::general]\naccount_name=Player\nlanguage=english\n\n[user::saves]\nlocal_save_path=steam_settings/saves\n",
  "app":
      "[app::general]\nbranch_name=public\n\n[app::dlcs]\nunlock_all=0\n12345=DLC\n\n[app::cloud_save::win]\ndir1={::WinSavedGames::}/MyGame\n",
  "overlay":
      "[overlay::general]\nenable_experimental_overlay=1\n\n[overlay::hotkeys]\nkey_combo=shift + tab\nscreenshot_combo=f12\n",
  "achievements":
      "[\n  {\n    \"name\": \"FIRST_LAUNCH\",\n    \"displayName\": \"First launch\",\n    \"description\": \"Launch the game\",\n    \"hidden\": \"0\",\n    \"icon\": \"images/first_launch.png\",\n    \"icongray\": \"images/first_launch_gray.png\"\n  }\n]\n",
  "stats":
      "[\n  {\"name\": \"score\", \"type\": \"int\", \"default\": \"0\", \"global\": \"0\"}\n]\n",
  "items":
      "{\n  \"2001\": {\"name\": \"Example item\", \"type\": \"item\"}\n}\n",
  "default_items": "{\n  \"1\": {\"definition\": 2001, \"quantity\": 1}\n}\n",
  "mods":
      "{\n  \"9422\": {\n    \"title\": \"Example mod\",\n    \"primary_filename\": \"metadata.json\",\n    \"preview_filename\": \"thumbnail.png\"\n  }\n}\n",
  "branches":
      "[\n  {\"name\": \"public\", \"description\": \"\", \"protected\": false, \"build_id\": 0, \"time_updated\": 0}\n]\n",
  "gc": "{\n  \"gc_profile\": \"tf2\",\n  \"gc_version\": 20091217\n}\n",
  "leaderboards": "high_score=2=1\nbest_time=1=3\n",
  "broadcasts": "192.168.3.255\nexample.test\n",
  "invites": "76561197960287930\n",
  "depots": "228986\n228990\n",
  "installed_apps": "480\n",
  "keys": "480=AAAAA-BBBBB-CCCCC\n",
  "groups": "103582791433980119\n",
  "clans": "103582791433980119\t\tGroup Name\t\tTag\n",
  "languages": "english\nschinese\njapanese\n",
  "appid": "480\n",
  "interfaces": "SteamClient015\nSteamUser017\nSteamFriends014\n",
  "game_controls": "Jump=A\nMove=LJOY=joystick_move\nDash=RTRIGGER=trigger\n",
  "menu_controls": "MenuUp=DUP,DLJOYUP\nSELECT=A\nCancel=B\n",
  "controller": "Jump=A\nMove=LJOY=joystick_move\n",
};
