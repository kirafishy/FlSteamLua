import 'package:fl_steam_lua/l10n/localization.dart';

String v38SectionLabel(AppLocalizations texts, String section) =>
    switch (section.toLowerCase()) {
      '' => texts.general,
      'user::general' => texts.v38SectionUserGeneral,
      'user::saves' => texts.v38SectionUserSaves,
      'app::general' => texts.v38SectionAppGeneral,
      'app::dlcs' => texts.onlineFixSectionDlc,
      'app::controller' => texts.v38SectionController,
      'app::cloud_saves' => texts.cloudSaves,
      _ => '[$section]',
    };

String v38FieldLabel(AppLocalizations texts, String section, String key) =>
    switch ((section.toLowerCase(), key.toLowerCase())) {
      ('user::general', 'account_name') => texts.accountName,
      ('user::general', 'account_steamid') => texts.steamId,
      ('user::general', 'language') => texts.onlineFixFieldLanguage,
      ('user::general', 'ticket') => texts.applicationTicketBase64,
      ('user::saves', 'local_save_path') => texts.localSavePath,
      ('app::general', 'build_id') => texts.onlineFixFieldBuildId,
      ('app::dlcs', 'unlock_all') => texts.onlineFixFieldUnlockAllDlc,
      ('app::controller', 'steam_input') => texts.steamInput,
      ('app::cloud_saves', 'enabled') => texts.emulatedCloudSaves,
      ('app::cloud_saves', 'create_default_dir') => texts.createCloudDirectory,
      _ => key,
    };

/// Numeric booleans also supported by the Goldberg configuration adapter.
bool isV38NumericBooleanField(String section, String key) =>
    switch ((section.toLowerCase(), key.toLowerCase())) {
      ('app::dlcs', 'unlock_all') ||
      ('app::controller', 'steam_input') ||
      ('app::cloud_saves', 'enabled') ||
      ('app::cloud_saves', 'create_default_dir') => true,
      _ => false,
    };
