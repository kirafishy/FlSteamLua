import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temporary;
  late Directory steam;
  late SettingsStore settings;
  late LibraryService library;
  final opened = <Uri>[];

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('lua-download-commands-');
    steam = await Directory(p.join(temporary.path, 'Steam')).create();
    final paths = AppPaths(p.join(temporary.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('steamPath', steam.path);
    opened.clear();
    library = LibraryService(
      paths: paths,
      settings: settings,
      processRunner: (command, args) async => ProcessResult(1, 0, <int>[], ''),
      uriOpener: (uri) async {
        opened.add(uri);
        return true;
      },
    );
  });

  tearDown(() async {
    library.dispose();
    settings.dispose();
    await temporary.delete(recursive: true);
  });

  Future<File> script(String content, {bool disabled = false}) async {
    final file = File(
      p.joinAll([
        steam.path,
        'config',
        'lua',
        if (disabled) 'Disable',
        '993090.lua',
      ]),
    );
    await file.parent.create(recursive: true);
    await file.writeAsString(content);
    await library.scan();
    return file;
  }

  test(
    'copies the selected app depot command without losing manifest digits',
    () async {
      const source =
          'addappid(993090)\n'
          'addappid(993091, 1, "fixture-key")\n'
          'setManifestid(993091, "335002223878656166", 0)\n';
      final file = await script(source);
      expect(library.games.single.appId, 993090);
      expect(
        await library.readLuaDownloadCommands(library.games.single.appId),
        'download_depot 993090 993091 335002223878656166',
      );
      expect(await file.readAsString(), source);
      expect(opened, isEmpty);
    },
  );

  test(
    'emits one line per pinned depot and retains the last full uint64 target',
    () async {
      await script('''
addappid(1)
setManifestid(993091, "335002223878656166")
setManifestid(993092, "18446744073709551615", 0)
setManifestid(993091, "9223372036854775809", 0)
''');
      expect(
        await library.readLuaDownloadCommands(993090),
        'download_depot 993090 993091 9223372036854775809\n'
        'download_depot 993090 993092 18446744073709551615',
      );
    },
  );

  test(
    'ignores commented and quoted calls and emits nothing without a literal pin',
    () async {
      final file = await script(r'''
-- setManifestid(993091, "1")
--[=[ setManifestid(993092, "2") ]=]
local example = "setManifestid(993093, '3')"
local multiline = [[setManifestid(993094, "4")]]
addappid(993095, 1, "fixture-key")
setManifestid(993096, "335002223878656166")
''');
      expect(
        await library.readLuaDownloadCommands(993090),
        'download_depot 993090 993096 335002223878656166',
      );
      await file.writeAsString('''
addappid(993090)
addappid(993091, 1, "fixture-key")
-- setManifestid(993091, "123")
setManifestid(993092, "18446744073709551616")
setManifestid(993093, manifestFromVariable)
''');
      expect(await library.readLuaDownloadCommands(993090), isEmpty);
    },
  );

  test(
    'reads the latest disk contents of a disabled Lua without enabling it',
    () async {
      final file = await script(
        'setManifestid(993091, "335002223878656166")',
        disabled: true,
      );
      expect(library.games.single.luaEnabled, isFalse);
      expect(
        await library.readLuaDownloadCommands(993090),
        'download_depot 993090 993091 335002223878656166',
      );
      await file.writeAsString('setManifestid(993092, "18446744073709551615")');
      expect(
        await library.readLuaDownloadCommands(993090),
        'download_depot 993090 993092 18446744073709551615',
      );
      expect(library.games.single.luaEnabled, isFalse);
      expect(await file.exists(), isTrue);
      expect(
        await File(p.join(steam.path, 'config', 'lua', '993090.lua')).exists(),
        isFalse,
      );
      expect(opened, isEmpty);
    },
  );
}
