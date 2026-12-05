class PatchIniEntry {
  const PatchIniEntry({
    required this.section,
    required this.key,
    required this.value,
  });

  final String section;
  final String key;
  final String value;
}

List<PatchIniEntry> readPatchIniEntries(String text) {
  final entries = <(String, String), PatchIniEntry>{};
  var section = '';
  for (final line in _withoutBom(text).split(RegExp(r'\r\n|\n|\r'))) {
    final clean = line.trim();
    if (clean.startsWith('[') && clean.endsWith(']')) {
      section = clean.substring(1, clean.length - 1);
    } else if (clean.isNotEmpty &&
        !clean.startsWith(';') &&
        !clean.startsWith('#')) {
      final split = clean.indexOf('=');
      if (split <= 0) continue;
      final key = clean.substring(0, split).trim();
      entries[(section, key)] = PatchIniEntry(
        section: section,
        key: key,
        value: clean.substring(split + 1).trim(),
      );
    }
  }
  return entries.values.toList();
}

/// Updates selected patch configuration values, preserving unrelated lines.
String updatePatchIniEntries(String text, Iterable<PatchIniEntry> entries) {
  var result = text;
  for (final entry in entries) {
    if (entry.key.trim().isEmpty ||
        entry.key.contains(RegExp(r'[=\r\n\x00]')) ||
        entry.section.contains(RegExp(r'[\[\]\r\n\x00]')) ||
        entry.value.contains(RegExp(r'[\r\n\x00]'))) {
      throw const FormatException('Invalid INI field');
    }
    result = _updateEntry(result, entry);
  }
  return result;
}

String _withoutBom(String text) =>
    text.startsWith('\uFEFF') ? text.substring(1) : text;

String _updateEntry(String text, PatchIniEntry entry) {
  final bom = text.startsWith('\uFEFF') ? '\uFEFF' : '';
  final content = _withoutBom(text);
  final lines = RegExp(r'[^\r\n]*(?:\r\n|\n|\r|$)')
      .allMatches(content)
      .map((match) => match.group(0)!)
      .where((line) => line.isNotEmpty)
      .toList();
  final newline = RegExp(r'\r\n|\n|\r').firstMatch(content)?.group(0) ?? '\n';
  var section = '';
  var insertion = entry.section.isEmpty ? 0 : -1;
  var found = false;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final clean = line.trim();
    if (clean.startsWith('[') && clean.endsWith(']')) {
      section = clean.substring(1, clean.length - 1);
      if (section == entry.section) insertion = i + 1;
      continue;
    }
    if (section != entry.section) continue;
    insertion = i + 1;
    if (clean.startsWith(';') || clean.startsWith('#')) continue;
    final split = line.indexOf('=');
    if (split < 0 || line.substring(0, split).trim() != entry.key) continue;
    final end = RegExp(r'(\r\n|\n|\r)$').firstMatch(line)?.group(0) ?? '';
    final value = line.substring(split + 1, line.length - end.length);
    final leading = RegExp(r'^\s*').firstMatch(value)!.group(0)!;
    final trailing = value.trim().isEmpty
        ? ''
        : RegExp(r'\s*$').firstMatch(value)!.group(0)!;
    lines[i] =
        '${line.substring(0, split + 1)}$leading${entry.value}$trailing$end';
    found = true;
  }
  if (found) return '$bom${lines.join()}';
  if (insertion < 0) {
    if (lines.isNotEmpty && !RegExp(r'[\r\n]$').hasMatch(lines.last)) {
      lines[lines.length - 1] += newline;
    }
    lines.add('[${entry.section}]$newline');
    insertion = lines.length;
  } else if (insertion > 0 &&
      !RegExp(r'[\r\n]$').hasMatch(lines[insertion - 1])) {
    lines[insertion - 1] += newline;
  }
  lines.insert(insertion, '${entry.key}=${entry.value}$newline');
  return '$bom${lines.join()}';
}
