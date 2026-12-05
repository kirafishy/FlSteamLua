import 'package:path/path.dart' as p;

import 'patch_ini.dart';

bool isOnlineFixConfigurationPath(String path) =>
    p.posix.basename(path.replaceAll('\\', '/')).toLowerCase() ==
    'onlinefix.ini';

class OnlineFixLanguage {
  const OnlineFixLanguage({
    required this.enabled,
    required this.value,
    required this.section,
    required this.key,
  });

  final bool enabled;
  final String value;
  final String section;
  final String key;
}

OnlineFixLanguage? readOnlineFixLanguage(String text) {
  final (section, languages) = _languageLines(_lines(text));
  final language =
      languages.where((line) => !line.commented).lastOrNull ??
      languages.firstOrNull;
  if (language != null) {
    return OnlineFixLanguage(
      enabled: !language.commented,
      value: language.value,
      section: language.section,
      key: language.key,
    );
  }
  if (section == null) return null;
  return OnlineFixLanguage(
    enabled: false,
    value: 'english',
    section: section,
    key: 'Language',
  );
}

List<PatchIniEntry> readOnlineFixEntries(String text) {
  final entries = readPatchIniEntries(text);
  if (entries.any(_isLanguage)) return entries;
  if (readOnlineFixLanguage(text) case final language?) {
    entries.add(
      PatchIniEntry(
        section: language.section,
        key: language.key,
        value: language.value,
      ),
    );
  }
  return entries;
}

String updateOnlineFixEntries(String text, Iterable<PatchIniEntry> entries) =>
    updatePatchIniEntries(text, entries);

String updateOnlineFixLanguage(
  String text, {
  required bool enabled,
  required String value,
}) {
  final lines = _lines(text);
  final (section, languages) = _languageLines(lines);
  if (languages.isEmpty) {
    if (!enabled) return text;
    return updatePatchIniEntries(text, [
      PatchIniEntry(section: section ?? 'Main', key: 'Language', value: value),
    ]);
  }
  final active = languages.where((line) => !line.commented).toList();
  final selected = enabled
      ? active.isNotEmpty
            ? active
            : [languages.first]
      : languages;
  for (final language in selected) {
    if (language.commented) {
      lines[language.index] = lines[language.index].replaceRange(
        language.markerOffset,
        language.markerOffset + 1,
        '',
      );
    }
  }
  final updated = updatePatchIniEntries(lines.join(), [
    for (final language in selected)
      PatchIniEntry(section: language.section, key: language.key, value: value),
  ]);
  if (enabled) return updated;
  final updatedLines = _lines(updated);
  for (final language in selected) {
    updatedLines[language.index] = updatedLines[language.index].replaceRange(
      language.markerOffset,
      language.markerOffset,
      language.marker.isEmpty ? '#' : language.marker,
    );
  }
  return updatedLines.join();
}

bool _isLanguage(PatchIniEntry entry) =>
    entry.section.toLowerCase() == 'main' &&
    entry.key.toLowerCase() == 'language';

List<String> _lines(String text) => RegExp(r'[^\r\n]*(?:\r\n|\n|\r|$)')
    .allMatches(text)
    .map((match) => match.group(0)!)
    .where((line) => line.isNotEmpty)
    .toList();

typedef _LanguageLine = ({
  int index,
  String section,
  String key,
  String value,
  String marker,
  int markerOffset,
  bool commented,
});

(String?, List<_LanguageLine>) _languageLines(List<String> lines) {
  var section = '';
  String? mainSection;
  final result = <_LanguageLine>[];
  final field = RegExp(
    r'^(\s*)([#;]?)(\s*)(Language)\s*=',
    caseSensitive: false,
  );
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index];
    final clean = line.replaceFirst(RegExp('^\uFEFF'), '').trim();
    if (clean.startsWith('[') && clean.endsWith(']')) {
      section = clean.substring(1, clean.length - 1);
      if (section.toLowerCase() == 'main') mainSection = section;
      continue;
    }
    if (section.toLowerCase() != 'main') continue;
    final match = field.firstMatch(line);
    if (match == null) continue;
    result.add((
      index: index,
      section: section,
      key: match.group(4)!,
      value: line.substring(match.end).trim(),
      marker: match.group(2)!,
      markerOffset: match.group(1)!.length,
      commented: match.group(2)!.isNotEmpty,
    ));
  }
  return (mainSection, result);
}
