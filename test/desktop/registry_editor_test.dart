import 'dart:io';

import 'package:fl_steam_lua/platform/windows/registry_editor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'ticket shortcut selects the game key without writing tickets',
    () async {
      final calls = <(String, List<String>)>[];
      await openSteamTicketRegistry(
        4348910,
        runProcess: (executable, arguments) async {
          calls.add((executable, arguments));
          return ProcessResult(1, 0, '', '');
        },
      );
      expect(calls.map((call) => call.$1), ['reg.exe', 'powershell.exe']);
      expect(calls.map((call) => call.$2), [
        [
          'add',
          r'HKCU\Software\Microsoft\Windows\CurrentVersion\Applets\Regedit',
          '/v',
          'LastKey',
          '/t',
          'REG_SZ',
          '/d',
          r'HKEY_CURRENT_USER\Software\Valve\Steam\Apps\4348910',
          '/f',
        ],
        [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          "Start-Process -FilePath regedit.exe -ArgumentList '/m' -ErrorAction Stop",
        ],
      ]);
    },
    skip: !Platform.isWindows,
  );

  test(
    'does not open the editor at an old key when navigation setup fails',
    () async {
      final calls = <String>[];
      await expectLater(
        openSteamTicketRegistry(
          10,
          runProcess: (executable, arguments) async {
            calls.add(executable);
            return ProcessResult(1, 1, '', 'Fixture access denied');
          },
        ),
        throwsA(isA<ProcessException>()),
      );
      expect(calls, ['reg.exe']);
    },
    skip: !Platform.isWindows,
  );
}
