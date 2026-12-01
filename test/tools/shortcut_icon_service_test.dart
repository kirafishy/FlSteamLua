import 'dart:io';
import 'dart:typed_data';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/steam_protocol/app_info.dart';
import 'package:fl_steam_lua/features/tools/shortcut_icon_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temporary, desktop, steam;
  late SettingsStore settings;
  late ShortcutIconService service;
  var requests = 0, lookups = 0, refreshes = 0;
  var failDownload = false;
  const hash = '0123456789abcdef0123456789abcdef01234567';
  final ico = Uint8List(62);
  ByteData.sublistView(ico)
    ..setUint16(2, 1, Endian.little)
    ..setUint16(4, 1, Endian.little)
    ..setUint32(14, 40, Endian.little)
    ..setUint32(18, 22, Endian.little)
    ..setUint32(22, 40, Endian.little);

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('shortcut-icon-test-');
    desktop = await Directory(p.join(temporary.path, 'Desktop')).create();
    steam = await Directory(p.join(temporary.path, 'Steam')).create();
    await File(p.join(steam.path, 'steam.exe')).writeAsBytes([77, 90]);
    final paths = AppPaths(p.join(temporary.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('steamPath', steam.path);
    await settings.set('language', 'en');
    requests = 0;
    lookups = 0;
    refreshes = 0;
    failDownload = false;
    service = ShortcutIconService(
      settings: settings,
      desktopResolver: () async => desktop.path,
      refreshIcons: () async {
        refreshes++;
      },
      appInfoReader: (id) async {
        lookups++;
        return SteamAppInfo.fromData(id, {
          'common': {'clienticon': hash},
        });
      },
      client: MockClient((request) async {
        requests++;
        expect(request.url.path, contains('/440/$hash.ico'));
        return failDownload
            ? http.Response('invalid', 200)
            : http.Response.bytes(ico, 200);
      }),
    );
  });
  tearDown(() async {
    service.dispose();
    settings.dispose();
    await temporary.delete(recursive: true);
  });

  Future<File> shortcut(
    String name,
    String content, {
    bool utf16 = false,
  }) async {
    final file = File(p.normalize(p.join(desktop.path, name)));
    await file.parent.create(recursive: true);
    if (utf16) {
      final bytes = Uint8List(2 + content.length * 2);
      final data = ByteData.sublistView(bytes)
        ..setUint16(0, 0xfeff, Endian.little);
      for (var i = 0; i < content.length; i++) {
        data.setUint16(2 + i * 2, content.codeUnitAt(i), Endian.little);
      }
      await file.writeAsBytes(bytes);
    } else {
      await file.writeAsString(content);
    }
    return file;
  }

  test('scan is recursive and only selects Steam URLs needing icons', () async {
    final valid = File(p.join(temporary.path, 'existing.ico'));
    await valid.writeAsBytes(ico);
    final broken = await shortcut(
      'nested/game.URL',
      '[InternetShortcut]\r\nURL=steam://rungameid/440\r\nIconFile=missing.ico\r\n',
    );
    await shortcut(
      'valid.url',
      '[InternetShortcut]\nURL=steam://rungameid/440\nIconFile=${valid.path}\nIconIndex=0\n',
    );
    await shortcut(
      'site.url',
      '[InternetShortcut]\nURL=https://example.test\n',
    );
    await shortcut(
      'non-steam-game.url',
      '[InternetShortcut]\nURL=steam://rungameid/18446744073709551615\n',
    );
    await shortcut(
      'game.lnk',
      '[InternetShortcut]\nURL=steam://rungameid/440\n',
    );
    final scan = await service.scan();
    expect(scan.directory, desktop.path);
    expect(scan.items.map((v) => v.path), [broken.path]);
    expect(scan.items.single.reason, ShortcutIconIssue.missing);
    expect(scan.skipped, 3);
    expect(requests, 0);
    expect(lookups, 0);
    expect(refreshes, 0);
  });

  test(
    'repair downloads once and only changes selected URL icon fields preserving UTF16',
    () async {
      final dangerous = File(p.join(temporary.path, 'outside.ico'));
      await dangerous.writeAsString('keep outside');
      final first = await shortcut(
        'first.url',
        '; custom\r\n[InternetShortcut]\r\nURL=steam://rungameid/440\r\nIconFile=${dangerous.path}\r\nIconIndex=7\r\nHotKey=0\r\n',
        utf16: true,
      );
      final second = await shortcut(
        'nested/second.url',
        '[InternetShortcut]\nURL=steam://rungameid/440\nComment=unchanged\n',
      );
      final skipped = await shortcut(
        'unselected.url',
        '[InternetShortcut]\nURL=steam://rungameid/440\n',
      );
      final before = await skipped.readAsBytes();
      final scan = await service.scan();
      final result = await service.repair(
        scan.items.where((item) => item.path != skipped.path).toList(),
      );
      expect(result.repaired, unorderedEquals([first.path, second.path]));
      expect(result.failed, isEmpty);
      expect(result.refreshError, isNull);
      expect(requests, 1);
      expect(lookups, 1);
      expect(refreshes, 1);
      expect(await dangerous.readAsString(), 'keep outside');
      expect(await skipped.readAsBytes(), before);
      final bytes = await first.readAsBytes();
      expect(bytes.take(2), [255, 254]);
      final data = ByteData.sublistView(bytes);
      final text = String.fromCharCodes([
        for (var i = 2; i < bytes.length; i += 2)
          data.getUint16(i, Endian.little),
      ]);
      final canonicalSteamPath = await Directory(
        steam.path,
      ).resolveSymbolicLinks();
      expect(
        text,
        '; custom\r\n[InternetShortcut]\r\nURL=steam://rungameid/440\r\nIconFile=${p.join(canonicalSteamPath, 'steam', 'games', '$hash.ico')}\r\nIconIndex=0\r\nHotKey=0\r\n',
      );
      expect((await service.scan()).items.map((v) => v.path), [skipped.path]);
    },
  );

  test(
    'changed shortcut and invalid ICO do not rewrite its contents',
    () async {
      final file = await shortcut(
        'game.url',
        '[InternetShortcut]\nURL=steam://rungameid/440\n',
      );
      var scan = await service.scan();
      await file.writeAsString(
        '[InternetShortcut]\nURL=steam://rungameid/730\n',
      );
      var result = await service.repair(scan.items);
      expect(result.failed.keys, [file.path]);
      expect(requests, 0);
      expect(refreshes, 0);
      await file.writeAsString(
        '[InternetShortcut]\nURL=steam://rungameid/440\n',
      );
      scan = await service.scan();
      final before = await file.readAsBytes();
      failDownload = true;
      result = await service.repair(scan.items);
      expect(result.failed.keys, [file.path]);
      expect(await file.readAsBytes(), before);
      expect(
        await File(p.join(steam.path, 'steam', 'games', '$hash.ico')).exists(),
        isFalse,
      );
      expect(refreshes, 0);
    },
  );
}
