import 'package:fl_steam_lua/features/patching/goldberg_controller_codec.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'repeated groups, inputs, actions, presets, activators and bindings survive',
    () {
      final files = GoldbergControllerCodec.convert(r'''
"controller_mappings"
{
  "group" {
    "id" "1"
    "mode" "four_buttons"
    "inputs" {
      "button_a" { "activators" {
        "Full_Press" { "bindings" {
          "binding" "game_action Gameplay Jump, Jump"
          "binding" "game_action Gameplay Use, Use"
        } }
        "Full_Press" {
          "bindings" { "binding" "game_action Gameplay Repeat, Repeat" }
          "bindings" { "binding" "game_action Gameplay Use, Use again" }
        }
      } }
    }
  }
  "group" {
    "id" "1"
    "inputs" { "button_y" { "activators" { "Full_Press" {
      "bindings" { "binding" "game_action Gameplay Jump, Jump" }
    } } } }
  }
  "group" {
    "id" "2"
    "inputs" { "button_x" { "activators" { "Full_Press" {
      "bindings" { "binding" "game_action Gameplay Jump, Jump" }
    } } } }
    "inputs" { "button_menu" { "activators" { "Full_Press" {
      "bindings" { "binding" "xinput_button BackAction, Back" }
    } } } }
  }
  "group" {
    "id" "3"
    "inputs" { "button_escape" { "activators" { "Full_Press" {
      "bindings" { "binding" "game_action Menu Pause, Pause" }
    } } } }
  }
  "actions" { "Gameplay" {} }
  "actions" { "Menu" {} }
  "preset" { "name" "Gameplay" "group_source_bindings" { "1" "button_diamond active" } }
  "preset" { "name" "Gameplay" "group_source_bindings" { "2" "switch active" } }
  "preset" { "name" "Menu" "group_source_bindings" { "3" "switch active" } }
}
''');
      expect(files.keys, ['controller/Gameplay.txt', 'controller/Menu.txt']);
      final actions = _actions(files['controller/Gameplay.txt']!);
      expect(actions['Jump']!.split(',').toSet(), {'A', 'X', 'Y'});
      expect(actions['Use'], 'A');
      expect(actions['Repeat'], 'A');
      expect(actions['BackAction'], 'BACK');
      expect(files['controller/Menu.txt'], 'Pause=START\n');
    },
  );

  test(
    'inactive groups and unsupported commands never become output files',
    () {
      final groups = [
        _group(
          1,
          inputs: _button('button_a', 'game_action Gameplay Hidden, Hidden'),
        ),
        _group(2, inputs: _button('button_b', 'key_press SPACE, Space')),
        _group(
          3,
          inputs: _button(
            'button_x',
            'game_action Gameplay Trackpad, Trackpad',
          ),
        ),
        _group(
          4,
          mode: 'mouse_joystick',
          inputs: _button('click', 'game_action Gameplay Mouse, Mouse'),
        ),
      ].join('\n');
      final preset = _preset('Gameplay', '''
      "1" "button_diamond inactive"
      "2" "switch active"
      "3" "left_trackpad active"
      "4" "joystick active"
    ''');
      expect(
        GoldbergControllerCodec.convert(_mapping('$groups$preset')),
        isEmpty,
      );
    },
  );

  test(
    'both analog triggers and sticks retain their analog modes and digital clicks',
    () {
      final groups = [
        _group(
          10,
          mode: 'trigger',
          gameActions: '"Gameplay" "Brake"',
          inputs: _button(
            'click',
            'game_action Gameplay BrakeClick, Brake click',
          ),
        ),
        _group(
          11,
          mode: 'trigger',
          gameActions: '"Gameplay" "Throttle"',
          inputs: _button(
            'click',
            'game_action Gameplay ThrottleClick, Throttle click',
          ),
        ),
        _group(
          12,
          mode: 'joystick_move',
          gameActions: '"Gameplay" "Move"',
          inputs: _button('click', 'game_action Gameplay CenterLeft, Center'),
        ),
        _group(
          13,
          mode: 'joystick_move',
          gameActions: '"Gameplay" "Camera"',
          inputs: _button('click', 'game_action Gameplay CenterRight, Center'),
        ),
        _group(14, mode: 'trigger', gameActions: '"Gameplay" "Inactive"'),
      ].join('\n');
      final preset = _preset('Gameplay', '''
      "10" "left_trigger active"
      "11" "right_trigger active"
      "12" "joystick active"
      "13" "right_joystick active"
      "14" "right_trigger inactive"
    ''');
      final files = GoldbergControllerCodec.convert(_mapping('$groups$preset'));
      expect(_actions(files['controller/Gameplay.txt']!), {
        'Brake': 'LTRIGGER=trigger',
        'BrakeClick': 'DLTRIGGER',
        'Throttle': 'RTRIGGER=trigger',
        'ThrottleClick': 'DRTRIGGER',
        'Move': 'LJOY=joystick_move',
        'CenterLeft': 'LSTICK',
        'Camera': 'RJOY=joystick_move',
        'CenterRight': 'RSTICK',
      });
    },
  );

  test(
    'stick dpad directions and physical dpad use the Goldberg input names',
    () {
      final groups = [
        _group(
          1,
          mode: 'dpad',
          inputs: [
            _button('dpad_north', 'game_action Gameplay MenuUp, Up'),
            _button('dpad_south', 'game_action Gameplay MenuDown, Down'),
            _button('dpad_east', 'game_action Gameplay MenuRight, Right'),
            _button('dpad_west', 'game_action Gameplay MenuLeft, Left'),
            _button('click', 'game_action Gameplay CenterLeft, Center'),
          ].join('\n'),
        ),
        _group(
          2,
          mode: 'dpad',
          inputs: [
            _button('dpad_north', 'game_action Gameplay ScrollUp, Up'),
            _button('dpad_south', 'game_action Gameplay ScrollDown, Down'),
            _button('dpad_east', 'game_action Gameplay ScrollRight, Right'),
            _button('dpad_west', 'game_action Gameplay ScrollLeft, Left'),
            _button('click', 'game_action Gameplay CenterRight, Center'),
          ].join('\n'),
        ),
        _group(
          3,
          mode: 'dpad',
          inputs: _button('dpad_north', 'game_action Gameplay MenuUp, Up'),
        ),
        _group(4, mode: 'joystick_move', gameActions: '"Gameplay" "Navigate"'),
      ].join('\n');
      final preset = _preset('Gameplay', '''
      "1" "joystick active"
      "2" "right_joystick active"
      "3" "dpad active"
      "4" "dpad active"
    ''');
      final actions = _actions(
        GoldbergControllerCodec.convert(
          _mapping('$groups$preset'),
        )['controller/Gameplay.txt']!,
      );
      expect(actions['MenuUp']!.split(',').toSet(), {'DLJOYUP', 'DUP'});
      expect(actions, containsPair('MenuDown', 'DLJOYDOWN'));
      expect(actions, containsPair('MenuLeft', 'DLJOYLEFT'));
      expect(actions, containsPair('MenuRight', 'DLJOYRIGHT'));
      expect(actions, containsPair('CenterLeft', 'LSTICK'));
      expect(actions, containsPair('ScrollUp', 'DRJOYUP'));
      expect(actions, containsPair('ScrollDown', 'DRJOYDOWN'));
      expect(actions, containsPair('ScrollLeft', 'DRJOYLEFT'));
      expect(actions, containsPair('ScrollRight', 'DRJOYRIGHT'));
      expect(actions, containsPair('CenterRight', 'RSTICK'));
      expect(actions, containsPair('Navigate', 'DPAD=joystick_move'));
    },
  );

  test(
    'analog and digital bindings for one action merge without losing the input mode',
    () {
      final groups = [
        _group(
          1,
          inputs: _button('button_a', 'game_action Gameplay Shared, Shared'),
        ),
        _group(2, mode: 'trigger', gameActions: '"Gameplay" "Shared"'),
      ].join('\n');
      final preset = _preset(
        'Gameplay',
        '"1" "button_diamond active" "2" "left_trigger active"',
      );
      final files = GoldbergControllerCodec.convert(_mapping('$groups$preset'));
      expect(
        _actions(
          files['controller/Gameplay.txt']!,
        )['Shared']!.split(',').toSet(),
        {'A', 'LTRIGGER=trigger'},
      );
    },
  );

  test('device buttons and rear paddles map to valid digital controls', () {
    final inputs = [
      _button('button_a', 'game_action Gameplay Jump, Jump'),
      _button('button_b', 'game_action Gameplay Back, Back'),
      _button('button_x', 'game_action Gameplay Light, Light'),
      _button('button_y', 'game_action Gameplay Heavy, Heavy'),
      _button('left_bumper', 'game_action Gameplay Left, Left'),
      _button('right_bumper', 'game_action Gameplay Right, Right'),
      _button('button_back_left', 'game_action Gameplay RearLeft, Rear'),
      _button('button_back_right', 'game_action Gameplay RearRight, Rear'),
      _button(
        'button_back_left_upper',
        'game_action Gameplay RearUpperLeft, Rear',
      ),
      _button(
        'button_back_right_upper',
        'game_action Gameplay RearUpperRight, Rear',
      ),
    ].join('\n');
    final files = GoldbergControllerCodec.convert(
      _mapping(
        '${_group(1, inputs: inputs)}${_preset('Gameplay', '"1" "switch active"')}',
      ),
    );
    expect(_actions(files['controller/Gameplay.txt']!), {
      'Jump': 'A',
      'Back': 'B',
      'Light': 'X',
      'Heavy': 'Y',
      'Left': 'LBUMPER',
      'Right': 'RBUMPER',
      'RearLeft': 'Y',
      'RearRight': 'A',
      'RearUpperLeft': 'X',
      'RearUpperRight': 'B',
    });
  });

  test(
    'unsafe action-set paths are rejected instead of renamed to another file',
    () {
      final group = _group(
        1,
        inputs: _button('button_a', 'xinput_button Accept, Accept'),
      );
      for (final name in [
        '../escape',
        r'..\escape',
        r'C:\escape',
        '.',
        '..',
        'CON',
        'nul.txt',
        'UI\nInjected',
        'UI\x00Injected',
        'UI.',
        ' UI',
        'UI ',
        'bad:name',
      ]) {
        expect(
          () => GoldbergControllerCodec.convert(
            _mapping('$group${_preset(name, '"1" "switch active"')}'),
          ),
          throwsFormatException,
          reason: name,
        );
      }
      final collision =
          '${_preset('Gameplay', '"1" "switch active"')}'
          '${_preset('gameplay', '"1" "switch active"')}';
      expect(
        () => GoldbergControllerCodec.convert(_mapping('$group$collision')),
        throwsFormatException,
      );
    },
  );

  test('action names and binding instructions cannot inject mapping lines', () {
    for (final instruction in [
      'game_action Gameplay Other=Injected, Other',
      'game_action Gameplay ../escape, Other',
      'game_action Gameplay #Comment, Other',
      'game_action Gameplay Other\nInjected, Other',
      'xinput_button Other\x00Injected, Other',
    ]) {
      final group = _group(1, inputs: _button('button_a', instruction));
      final preset = _preset('Gameplay', '"1" "switch active"');
      expect(
        () => GoldbergControllerCodec.convert(_mapping('$group$preset')),
        throwsFormatException,
      );
    }
    final group = _group(
      1,
      mode: 'trigger',
      gameActions: '"Gameplay" "Bad Name"',
    );
    expect(
      () => GoldbergControllerCodec.convert(
        _mapping('$group${_preset('Gameplay', '"1" "left_trigger active"')}'),
      ),
      throwsFormatException,
    );
  });

  test(
    'KV1 comments, BOM, conditions and repeated source IDs retain active bindings',
    () {
      final vdf =
          '\ufeff// Controller fixture\n${_mapping('''
      ${_group(1, inputs: _button('button_a', 'xinput_button Accept, Accept'))}
      "preset" {
        "name" "default"
        "group_source_bindings" {
          "1" "switch inactive"
          "1" "switch active" [\$WIN32]
        }
      }
    ''')}';
      expect(GoldbergControllerCodec.convert(vdf), {
        'controller/default.txt': 'Accept=A\n',
      });
    },
  );

  test('malformed KV1 fails and unregistered presets do not claim support', () {
    for (final text in [
      '',
      '"controller_mappings" {',
      '"key"',
      '"controller_mappings" { "name" "unterminated }',
      '}',
      '"controller_mappings" {} "controller_mappings" {}',
    ]) {
      expect(
        () => GoldbergControllerCodec.convert(text),
        throwsFormatException,
      );
    }
    final group = _group(
      1,
      inputs: _button('button_a', 'xinput_button Accept, Accept'),
    );
    expect(
      GoldbergControllerCodec.convert(
        _mapping('$group${_preset('Unregistered', '"1" "switch active"')}'),
      ),
      isEmpty,
    );
  });
}

String _mapping(String children) =>
    '''
"controller_mappings" {
  "actions" { "Gameplay" {} "Menu" {} }
  $children
}
''';

String _group(
  int id, {
  String mode = 'four_buttons',
  String inputs = '',
  String gameActions = '',
}) =>
    '''
"group" {
  "id" "$id"
  "mode" "$mode"
  "inputs" { $inputs }
  "gameactions" { $gameActions }
}
''';

String _preset(String name, String sources) =>
    '''
"preset" {
  "name" ${_quote(name)}
  "group_source_bindings" { $sources }
}
''';

String _button(String name, String binding) =>
    '''
${_quote(name)} {
  "activators" { "Full_Press" { "bindings" {
    "binding" ${_quote(binding)}
  } } }
}
''';

String _quote(String value) =>
    '"${value.replaceAll('\\', '\\\\').replaceAll('"', '\\"').replaceAll('\n', r'\n').replaceAll('\r', r'\r').replaceAll('\t', r'\t').replaceAll('\x00', r'\0')}"';

Map<String, String> _actions(String content) => {
  for (final line in content.split('\n'))
    if (line.isNotEmpty)
      line.substring(0, line.indexOf('=')): line.substring(
        line.indexOf('=') + 1,
      ),
};
