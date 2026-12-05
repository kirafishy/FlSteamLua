import 'package:path/path.dart' as p;

import 'patch_ini.dart';

class V38SteamIdentity {
  const V38SteamIdentity({required this.name, required this.steamId});

  final String name;
  final String steamId;

  void validate() {
    if (name.trim().isEmpty || name.contains(RegExp(r'[\r\n\x00]'))) {
      throw const FormatException('Invalid Steam account name');
    }
    if (!RegExp(r'^\d{17}$').hasMatch(steamId)) {
      throw const FormatException('Invalid SteamID64');
    }
  }
}

bool isV38ConfigurationPath(String path) =>
    switch (p.posix.basename(path.replaceAll('\\', '/')).toLowerCase()) {
      'configs.user.ini' || 'configs.app.ini' => true,
      _ => false,
    };

bool isV38UserConfigurationPath(String path) =>
    p.posix.basename(path.replaceAll('\\', '/')).toLowerCase() ==
    'configs.user.ini';

class V38IniEntry extends PatchIniEntry {
  const V38IniEntry({
    required super.section,
    required super.key,
    required super.value,
  });
}

List<V38IniEntry> readV38Entries(String text) => [
  for (final entry in readPatchIniEntries(text))
    V38IniEntry(section: entry.section, key: entry.key, value: entry.value),
];

/// Updates the requested INI values without reserializing unrelated lines.
String updateV38Entries(String text, Iterable<V38IniEntry> entries) =>
    updatePatchIniEntries(text, entries);

String writeV38Identity(String text, V38SteamIdentity identity) {
  identity.validate();
  return updateV38Entries(text, [
    V38IniEntry(
      section: 'user::general',
      key: 'account_name',
      value: identity.name,
    ),
    V38IniEntry(
      section: 'user::general',
      key: 'account_steamid',
      value: identity.steamId,
    ),
  ]);
}
