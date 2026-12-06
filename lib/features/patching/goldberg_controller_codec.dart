// Mapping follows SteamAutoCrack.Core/Utils/EMUGameInfo.cs and the Goldberg
// release README's controller format. SPDX-License-Identifier: GPL-3.0-only
import 'package:path/path.dart' as p;

/// Converts a Steam Input controller VDF to Goldberg action-set documents.
/// Repeated KV1 keys retain their order and all supported active bindings.
abstract final class GoldbergControllerCodec {
  /// Returns POSIX paths relative to `steam_settings`. Unsupported mappings
  /// produce no files; malformed VDF or unsafe output names throw.
  static Map<String, String> convert(String vdf) {
    final document = _KvReader(vdf).read();
    final mappings = document.objects('controller_mappings').toList();
    if (mappings.length != 1) {
      throw const FormatException('Expected one controller_mappings object');
    }
    final mapping = mappings.single;
    final groups = <String, List<_KvNode>>{};
    for (final group in mapping.objects('group')) {
      final id = group.value('id');
      if (id == null || id.isEmpty || _nonDigit.hasMatch(id)) continue;
      final normalized = BigInt.parse(id).toString();
      groups.putIfAbsent(normalized, () => []).add(group);
    }
    final actionSets = <String>{};
    for (final actions in mapping.objects('actions')) {
      for (final actionSet in actions.children!) {
        if (actionSet.children == null) continue;
        _presetName(actionSet.name);
        actionSets.add(actionSet.name.toLowerCase());
      }
    }

    final presets = <String, Map<String, Set<String>>>{};
    final filenames = <String, String>{};
    for (final preset in mapping.objects('preset')) {
      final name = preset.value('name');
      if (name == null) continue;
      _presetName(name);
      if (!actionSets.contains(name.toLowerCase()) &&
          name.toLowerCase() != 'default') {
        continue;
      }
      final previous = filenames[name.toLowerCase()];
      if (previous != null && previous != name) {
        throw const FormatException('Action-set filenames differ only by case');
      }
      filenames[name.toLowerCase()] = name;
      final actions = presets.putIfAbsent(name, () => {});
      for (final sources in preset.objects('group_source_bindings')) {
        for (final reference in sources.children!) {
          final sourceText = reference.scalar;
          if (sourceText == null ||
              reference.name.isEmpty ||
              _nonDigit.hasMatch(reference.name)) {
            continue;
          }
          final source = _instruction(sourceText);
          if (source.length < 2 || source[1].toLowerCase() != 'active') {
            continue;
          }
          final sourceName = source.first.toLowerCase();
          final id = BigInt.parse(reference.name).toString();
          for (final group in groups[id] ?? const <_KvNode>[]) {
            if (_digitalSources.contains(sourceName)) {
              _digitalBindings(group, actions, _digitalButtons);
            }
            final mode = group.value('mode')?.toLowerCase();
            if (sourceName == 'left_trigger' || sourceName == 'right_trigger') {
              if (mode != 'trigger') continue;
              final left = sourceName == 'left_trigger';
              _analogBindings(
                group,
                name,
                actions,
                left ? 'LTRIGGER=trigger' : 'RTRIGGER=trigger',
              );
              _digitalBindings(
                group,
                actions,
                _digitalButtons,
                forced: left ? 'DLTRIGGER' : 'DRTRIGGER',
              );
            } else if (_joystickSources.contains(sourceName)) {
              if (mode == 'joystick_move') {
                final analog = switch (sourceName) {
                  'joystick' => 'LJOY',
                  'right_joystick' => 'RJOY',
                  _ => 'DPAD',
                };
                _analogBindings(group, name, actions, '$analog=joystick_move');
                if (sourceName != 'dpad') {
                  _digitalBindings(
                    group,
                    actions,
                    _digitalButtons,
                    forced: sourceName == 'joystick' ? 'LSTICK' : 'RSTICK',
                  );
                }
              } else if (mode == 'dpad' && sourceName != 'dpad') {
                _digitalBindings(
                  group,
                  actions,
                  sourceName == 'joystick' ? _leftJoystick : _rightJoystick,
                );
              }
            }
          }
        }
      }
    }

    return {
      for (final preset in presets.entries)
        if (preset.value.isNotEmpty)
          p.posix.join(
            'controller',
            '${preset.key}.txt',
          ): '${preset.value.entries.map((action) => '${action.key}=${action.value.join(',')}').join('\n')}\n',
    };
  }

  static void _digitalBindings(
    _KvNode group,
    Map<String, Set<String>> actions,
    Map<String, String> buttons, {
    String? forced,
  }) {
    for (final inputs in group.objects('inputs')) {
      for (final input in inputs.children!) {
        final button = forced ?? buttons[input.name.toLowerCase()];
        if (button == null || input.children == null) continue;
        for (final activators in input.objects('activators')) {
          for (final activation in activators.children!) {
            if (activation.children == null) continue;
            for (final bindings in activation.objects('bindings')) {
              for (final binding in bindings.named('binding')) {
                final text = binding.scalar;
                if (text == null) continue;
                final instruction = _instruction(text);
                if (instruction.isEmpty) continue;
                final String action;
                switch (instruction.first.toLowerCase()) {
                  case 'game_action':
                    if (instruction.length < 3) continue;
                    action = instruction[2];
                  case 'xinput_button':
                    if (instruction.length < 2) continue;
                    action = instruction[1];
                  default:
                    continue;
                }
                final name = action.endsWith(',')
                    ? action.substring(0, action.length - 1)
                    : action;
                _actionName(name);
                actions.putIfAbsent(name, () => {}).add(button);
              }
            }
          }
        }
      }
    }
  }

  static void _analogBindings(
    _KvNode group,
    String preset,
    Map<String, Set<String>> actions,
    String binding,
  ) {
    for (final gameActions in group.objects('gameactions')) {
      for (final action in gameActions.named(preset)) {
        final name = action.scalar;
        if (name == null || name.isEmpty) continue;
        _actionName(name);
        actions.putIfAbsent(name, () => {}).add(binding);
      }
    }
  }

  static List<String> _instruction(String value) {
    if (_instructionControls.hasMatch(value)) {
      throw const FormatException('Controller bindings must fit on one line');
    }
    final text = value.trim();
    return text.isEmpty ? const [] : text.split(RegExp(r'[ \t]+'));
  }

  static void _presetName(String value) {
    if (value.isEmpty ||
        value != value.trim() ||
        value == '.' ||
        value == '..' ||
        value.endsWith('.') ||
        _controls.hasMatch(value) ||
        RegExp(r'[<>:"/\\|?*]').hasMatch(value) ||
        _reservedName.hasMatch(value)) {
      throw const FormatException('Invalid controller action-set filename');
    }
  }

  static void _actionName(String value) {
    if (value.isEmpty ||
        _controls.hasMatch(value) ||
        RegExp(r'[\s=,/\\]').hasMatch(value) ||
        value.startsWith('#') ||
        value.startsWith(';')) {
      throw const FormatException('Invalid controller action name');
    }
  }

  static final _nonDigit = RegExp(r'[^0-9]');
  static final _controls = RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]');
  static final _instructionControls = RegExp(
    r'[\x00-\x08\x0a-\x1f\x7f-\x9f\u2028\u2029]',
  );
  static final _reservedName = RegExp(
    r'^(?:con|prn|aux|nul|com[1-9]|lpt[1-9])(?:\.|$)',
    caseSensitive: false,
  );
  static const _digitalSources = {'switch', 'button_diamond', 'dpad'};
  static const _joystickSources = {'joystick', 'right_joystick', 'dpad'};
  static const _digitalButtons = {
    'button_a': 'A',
    'button_b': 'B',
    'button_x': 'X',
    'button_y': 'Y',
    'dpad_north': 'DUP',
    'dpad_south': 'DDOWN',
    'dpad_east': 'DRIGHT',
    'dpad_west': 'DLEFT',
    'button_escape': 'START',
    'button_menu': 'BACK',
    'left_bumper': 'LBUMPER',
    'right_bumper': 'RBUMPER',
    'button_back_left': 'Y',
    'button_back_right': 'A',
    'button_back_left_upper': 'X',
    'button_back_right_upper': 'B',
  };
  static const _leftJoystick = {
    'dpad_north': 'DLJOYUP',
    'dpad_south': 'DLJOYDOWN',
    'dpad_east': 'DLJOYRIGHT',
    'dpad_west': 'DLJOYLEFT',
    'click': 'LSTICK',
  };
  static const _rightJoystick = {
    'dpad_north': 'DRJOYUP',
    'dpad_south': 'DRJOYDOWN',
    'dpad_east': 'DRJOYRIGHT',
    'dpad_west': 'DRJOYLEFT',
    'click': 'RSTICK',
  };
}

class _KvNode {
  const _KvNode(this.name, {this.scalar, this.children});

  final String name;
  final String? scalar;
  final List<_KvNode>? children;

  Iterable<_KvNode> named(String key) =>
      children!.where((node) => node.name.toLowerCase() == key.toLowerCase());

  Iterable<_KvNode> objects(String key) =>
      named(key).where((node) => node.children != null);

  String? value(String key) =>
      named(key).map((node) => node.scalar).whereType<String>().firstOrNull;
}

class _KvToken {
  const _KvToken(this.text, {this.quoted = false});
  final String text;
  final bool quoted;

  bool get condition => !quoted && text.startsWith('[') && text.endsWith(']');
}

/// KV1 is an ordered tree here: objects and scalars may repeat any key.
class _KvReader {
  _KvReader(this.text);
  final String text;
  int _offset = 0;
  _KvToken? _pending;

  _KvNode read() => _KvNode('', children: _block(0, nested: false));

  List<_KvNode> _block(int depth, {required bool nested}) {
    if (depth > 128) _error('Controller VDF nesting exceeds 128 levels');
    final children = <_KvNode>[];
    while (true) {
      final key = _token();
      if (key == null) {
        if (nested) _error('Unclosed controller VDF object');
        return children;
      }
      if (key.condition) continue;
      if (!key.quoted && key.text == '}') {
        if (!nested) _error('Unexpected closing brace');
        return children;
      }
      if (!key.quoted && key.text == '{') {
        _error('Expected a controller VDF key');
      }
      final value = _token();
      if (value == null || (!value.quoted && value.text == '}')) {
        _error('Missing controller VDF value');
      }
      children.add(
        !value.quoted && value.text == '{'
            ? _KvNode(key.text, children: _block(depth + 1, nested: true))
            : _KvNode(key.text, scalar: value.text),
      );
      final next = _token();
      if (next != null && !next.condition) _pending = next;
    }
  }

  _KvToken? _token() {
    if (_pending case final pending?) {
      _pending = null;
      return pending;
    }
    _space();
    if (_offset == text.length) return null;
    final character = text[_offset++];
    if (character == '{' || character == '}') return _KvToken(character);
    if (character == '"') {
      final buffer = StringBuffer();
      while (_offset < text.length) {
        final current = text[_offset++];
        if (current == '"') return _KvToken(buffer.toString(), quoted: true);
        if (current == '\\' && _offset < text.length) {
          final escaped = text[_offset++];
          buffer.write(switch (escaped) {
            'n' => '\n',
            'r' => '\r',
            't' => '\t',
            '0' => '\x00',
            '"' => '"',
            '\\' => '\\',
            _ => '\\$escaped',
          });
        } else {
          buffer.write(current);
        }
      }
      _error('Unterminated controller VDF string');
    }
    final start = _offset - 1;
    while (_offset < text.length) {
      final current = text[_offset];
      if (_whitespace(current) || current == '{' || current == '}') break;
      if (current == '/' &&
          _offset + 1 < text.length &&
          text[_offset + 1] == '/') {
        break;
      }
      _offset++;
    }
    return _KvToken(text.substring(start, _offset));
  }

  void _space() {
    while (_offset < text.length) {
      if (_whitespace(text[_offset]) ||
          (_offset == 0 && text.codeUnitAt(_offset) == 0xfeff)) {
        _offset++;
      } else if (text[_offset] == '/' &&
          _offset + 1 < text.length &&
          text[_offset + 1] == '/') {
        _offset += 2;
        while (_offset < text.length && text[_offset] != '\n') {
          _offset++;
        }
      } else {
        return;
      }
    }
  }

  bool _whitespace(String value) =>
      value == ' ' || value == '\t' || value == '\r' || value == '\n';

  Never _error(String message) => throw FormatException(message, text, _offset);
}
