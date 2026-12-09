import 'package:fl_steam_lua/l10n/localization.dart';

String onlineFixSectionLabel(AppLocalizations texts, String section) =>
    switch (section.toLowerCase()) {
      '' => texts.general,
      'main' => texts.onlineFixSectionMain,
      'misc' => texts.onlineFixSectionMisc,
      'interfaces' => texts.onlineFixSectionInterfaces,
      'achievements' => texts.onlineFixSectionAchievements,
      'dlc' => texts.onlineFixSectionDlc,
      'hashes' => texts.onlineFixSectionHashes,
      _ => '[$section]',
    };

String onlineFixFieldLabel(
  AppLocalizations texts,
  String section,
  String key,
) => switch ((section.toLowerCase(), key.toLowerCase())) {
  ('main', 'realappid') => texts.onlineFixFieldRealAppId,
  ('main', 'fakeappid') => texts.onlineFixFieldFakeAppId,
  ('main', 'buildid') => texts.onlineFixFieldBuildId,
  ('main', 'installdir') => texts.onlineFixFieldInstallDir,
  ('main', 'unlockalldlc') => texts.onlineFixFieldUnlockAllDlc,
  ('main', 'language') => texts.onlineFixFieldLanguage,
  ('main', 'purchaseunixtime') => texts.onlineFixFieldPurchaseUnixTime,
  ('main', 'enableoverlay') => texts.onlineFixFieldEnableOverlay,
  ('main', 'accountname') => texts.accountName,
  ('misc', 'extraprotection') => texts.onlineFixFieldExtraProtection,
  ('misc', 'photonintegration') => texts.onlineFixFieldPhotonIntegration,
  ('misc', 'emulateticket') => texts.onlineFixFieldEmulateTicket,
  ('misc', 'steamremoteplay') => texts.onlineFixFieldSteamRemotePlay,
  ('interfaces', 'apps') => texts.onlineFixInterfaceApps,
  ('interfaces', 'user') => texts.onlineFixInterfaceUser,
  ('interfaces', 'utils') => texts.onlineFixInterfaceUtils,
  ('interfaces', 'storage') => texts.onlineFixInterfaceStorage,
  ('interfaces', 'userstats') => texts.onlineFixInterfaceUserStats,
  ('interfaces', 'friends') => texts.onlineFixInterfaceFriends,
  ('interfaces', 'ugc') => texts.onlineFixInterfaceUgc,
  ('interfaces', 'inventory') => texts.onlineFixInterfaceInventory,
  ('interfaces', 'appticket') => texts.onlineFixInterfaceAppTicket,
  _ => key,
};
