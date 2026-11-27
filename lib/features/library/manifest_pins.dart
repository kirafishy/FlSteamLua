/// Literal manifest targets in Lua source. Parsing never executes Lua.
class LuaManifestPins {
  LuaManifestPins._(Map<int, String> values)
    : values = Map.unmodifiable(values);

  final Map<int, String> values;

  factory LuaManifestPins.parse(String source) {
    final tokens = _tokens(source);
    final values = <int, String>{};
    final blocks = <String>[];
    for (var i = 0; i < tokens.length; i++) {
      final token = tokens[i];
      if (token.string) continue;
      // Only top-level calls are automatic targets. A literal in a function,
      // conditional or loop says nothing about whether Lua will execute it.
      switch (token.text) {
        case 'function':
        case 'if':
        case 'repeat':
          blocks.add(token.text);
          continue;
        case 'for':
        case 'while':
          blocks.add('loopBeforeDo');
          continue;
        case 'do':
          if (blocks.lastOrNull == 'loopBeforeDo') {
            blocks[blocks.length - 1] = 'loop';
          } else {
            blocks.add('do');
          }
          continue;
        case 'end':
        case 'until':
          if (blocks.isNotEmpty) blocks.removeLast();
          continue;
      }
      if (blocks.isNotEmpty ||
          i + 5 >= tokens.length ||
          token.text.toLowerCase() != 'setmanifestid') {
        continue;
      }
      if (i > 0 && {'.', ':', 'function'}.contains(tokens[i - 1].text)) {
        continue;
      }
      if (!_symbol(tokens[i + 1], '(') ||
          tokens[i + 2].string ||
          !_symbol(tokens[i + 3], ',')) {
        continue;
      }
      final depot = _decimal(tokens[i + 2].text, _maxDepot);
      final gidToken = tokens[i + 4];
      final gid = _decimal(
        gidToken.text,
        gidToken.string ? _maxGid : _maxLuaInteger,
      );
      if (depot == null || gid == null) continue;
      var closing = i + 5;
      // The optional literal size does not affect the manifest target.
      if (_symbol(tokens[closing], ',') && closing + 2 < tokens.length) {
        if (_unsigned.hasMatch(tokens[closing + 1].text)) closing += 2;
      }
      if (!_symbol(tokens[closing], ')')) continue;
      values[depot.toInt()] = gid.toString();
      i = closing;
    }
    return LuaManifestPins._(values);
  }

  /// Removing a pin does not request validation; a new or changed target does.
  bool addsOrChanges(LuaManifestPins previous) =>
      values.entries.any((entry) => previous.values[entry.key] != entry.value);
}

enum LuaValidationStatus {
  notNeeded,
  requested,
  skippedRunning,
  skippedKernelUnavailable,
  failed,
}

class LuaValidationResult {
  const LuaValidationResult(this.status, {this.error});
  final LuaValidationStatus status;
  final Object? error;
}

enum GameValidationUnavailable implements Exception { notInstalled, running }

final _unsigned = RegExp(r'^\d+$');
final _maxDepot = BigInt.from(0xffffffff);
final _maxGid = BigInt.parse('18446744073709551615');
final _maxLuaInteger = BigInt.parse('9223372036854775807');

BigInt? _decimal(String value, BigInt maximum) {
  if (!_unsigned.hasMatch(value)) return null;
  final number = BigInt.parse(value);
  return number > BigInt.zero && number <= maximum ? number : null;
}

typedef _Token = ({String text, bool string});

bool _symbol(_Token token, String value) =>
    !token.string && token.text == value;

// Keep strings and comments as lexical units so their contents cannot look like
// executable calls. This follows TicketLuaCleanup's existing scanning pattern.
List<_Token> _tokens(String source) {
  final result = <_Token>[];
  final whitespace = RegExp(r'\s');
  final longOpen = RegExp(r'\[(=*)\[');
  final word = RegExp(r'[A-Za-z_][A-Za-z0-9_]*|\d+');
  var i = 0;
  while (i < source.length) {
    if (whitespace.hasMatch(source[i])) {
      i++;
      continue;
    }
    final comment = source.startsWith('--', i);
    if (comment) i += 2;
    final bracket = longOpen.matchAsPrefix(source, i);
    if (bracket != null) {
      final closing = ']${bracket[1]}]';
      final end = source.indexOf(closing, bracket.end);
      if (end < 0) break;
      if (!comment) {
        var text = source.substring(bracket.end, end);
        if (text.startsWith('\r\n')) {
          text = text.substring(2);
        } else if (text.startsWith('\n')) {
          text = text.substring(1);
        }
        result.add((text: text, string: true));
      }
      i = end + closing.length;
      continue;
    }
    if (comment) {
      final end = source.indexOf('\n', i);
      i = end < 0 ? source.length : end;
      continue;
    }
    final quote = source[i];
    if (quote == '"' || quote == "'") {
      final start = ++i;
      while (i < source.length && source[i] != quote) {
        i += source[i] == r'\' ? 2 : 1;
      }
      if (i >= source.length) break;
      result.add((text: source.substring(start, i), string: true));
      i++;
      continue;
    }
    final start = i;
    i = word.matchAsPrefix(source, i)?.end ?? i + 1;
    result.add((text: source.substring(start, i), string: false));
  }
  return result;
}
