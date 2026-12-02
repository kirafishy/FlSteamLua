import 'dart:io';

import 'package:fl_steam_lua/platform/desktop/store_integration.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  const executable = r'C:\软件目录\FlSteamLua Beta\fl_steam_lua.exe';
  const key = r'HKCU\Software\Classes\flsteamlua';
  const commandKey = '$key\\shell\\open\\command';

  test(
    'enabling registers the current executable and a URL protocol marker',
    () async {
      final calls = <List<String>>[];
      final service = StoreIntegration(
        executable: executable,
        runner: (exe, args) async {
          expect(exe, 'reg.exe');
          calls.add(args);
          return ProcessResult(1, 0, '', '');
        },
      );
      await service.setEnabled(true);
      expect(calls, [
        ['add', key, '/ve', '/t', 'REG_SZ', '/d', 'URL:FlSteamLua', '/f'],
        [
          'add',
          commandKey,
          '/ve',
          '/t',
          'REG_SZ',
          '/d',
          '"$executable" "%1"',
          '/f',
        ],
        ['add', key, '/v', 'URL Protocol', '/t', 'REG_SZ', '/d', '', '/f'],
      ]);
    },
  );

  for (final markerPresent in [true, false]) {
    test(
      'own command needs the protocol marker present=$markerPresent',
      () async {
        final service = StoreIntegration(
          executable: executable,
          runner: (_, args) async => args.contains('/ve')
              ? ProcessResult(
                  1,
                  0,
                  '(默认)    REG_SZ    "${executable.toUpperCase()}" "%1"\r\n',
                  '',
                )
              : ProcessResult(
                  1,
                  markerPresent ? 0 : 1,
                  '    URL Protocol    REG_SZ    \r\n',
                  '',
                ),
        );
        expect(await service.isEnabled(), markerPresent);
      },
    );
  }

  test('another installed copy is neither enabled nor removed', () async {
    final calls = <List<String>>[];
    final service = StoreIntegration(
      executable: executable,
      runner: (_, args) async {
        calls.add(args);
        return ProcessResult(
          1,
          0,
          '(Default)    REG_SZ    "C:\\Other\\fl_steam_lua.exe" "%1"',
          '',
        );
      },
    );
    expect(await service.isEnabled(), isFalse);
    await service.setEnabled(false);
    expect(calls.every((args) => args.first == 'query'), isTrue);
  });

  test('disabling removes an owned partial registration', () async {
    final calls = <List<String>>[];
    final service = StoreIntegration(
      executable: executable,
      runner: (_, args) async {
        calls.add(args);
        return ProcessResult(
          1,
          0,
          '(Default)    REG_SZ    "$executable" "%1"',
          '',
        );
      },
    );
    await service.setEnabled(false);
    expect(calls, [
      ['query', commandKey, '/ve'],
      ['delete', key, '/f'],
    ]);
  });

  test('registration failure stops the remaining writes', () async {
    final calls = <List<String>>[];
    final service = StoreIntegration(
      executable: executable,
      runner: (_, args) async {
        calls.add(args);
        return ProcessResult(1, calls.length == 2 ? 5 : 0, '', 'Access denied');
      },
    );
    await expectLater(
      service.setEnabled(true),
      throwsA(isA<ProcessException>()),
    );
    expect(calls, hasLength(2));
  });

  test(
    'extension availability follows the current executable directory',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'fl-store-integration-',
      );
      addTearDown(() => root.delete(recursive: true));
      final service = StoreIntegration(
        executable: p.join(root.path, 'fl_steam_lua.exe'),
      );
      expect(
        service.extensionDirectory,
        p.join(root.path, 'extensions', 'steam-store'),
      );
      expect(await service.hasExtension(), isFalse);
      final manifest = File(
        p.join(service.extensionDirectory, 'manifest.json'),
      );
      await manifest.parent.create(recursive: true);
      await manifest.writeAsString('{}');
      expect(await service.hasExtension(), isTrue);
    },
  );
}
