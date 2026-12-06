import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/platform/desktop/store_extension_installer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  const id = 'abcdefghijklmnopabcdefghijklmnop';
  const key =
      r'HKCU\Software\Google\Chrome\Extensions'
      '\\$id';
  late Directory root;
  late StoreExtensionInstaller installer;
  late Map<String, String> registry;
  late List<List<String>> calls;
  late List<String> launched;
  String? failValue;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('store-extension-test-');
    registry = {};
    calls = [];
    launched = [];
    failValue = null;
    installer = StoreExtensionInstaller(
      executable: p.join(root.path, 'app', 'FlSteamLua.exe'),
      dataDirectory: p.join(root.path, '用户 数据'),
      launcher: (exe, args) async => launched.addAll([exe, ...args]),
      runner: (_, args) async {
        calls.add(args);
        final value = args.contains('/v') ? args[args.indexOf('/v') + 1] : '';
        final entry = '${args[1]}|$value';
        switch (args.first) {
          case 'query':
            return ProcessResult(
              1,
              registry.containsKey(entry) ? 0 : 1,
              '    $value    REG_SZ    ${registry[entry]}\r\n',
              '',
            );
          case 'add':
            if (value == failValue) return ProcessResult(1, 5, '', 'denied');
            registry[entry] = args[args.indexOf('/d') + 1];
          case 'delete':
            registry.removeWhere((name, _) => name.startsWith('${args[1]}|'));
        }
        return ProcessResult(1, 0, '', '');
      },
    );
    final source = Directory(p.join(installer.bundleDirectory, 'steam-store'));
    await source.create(recursive: true);
    await File(
      p.join(source.path, 'manifest.json'),
    ).writeAsString('{"version":"1.0.0"}');
    await File(
      p.join(source.path, 'store.js'),
    ).writeAsString('// bundled code');
    await File(
      p.join(installer.bundleDirectory, 'steam-store.crx'),
    ).writeAsString('fixture');
    await File(
      p.join(installer.bundleDirectory, 'steam-store.json'),
    ).writeAsString(
      jsonEncode({
        'id': id,
        'version': '1.0.0',
        'publicKey': 'fixture-public-key',
      }),
    );
    await File(
      p.join(root.path, 'app', 'store_native_host.exe'),
    ).writeAsString('fixture host');
  });
  tearDown(() => root.delete(recursive: true));

  test(
    'base relocation updates only registrations owned by its old directory',
    () async {
      await installer.installSteam();
      final previous = installer.dataDirectory;
      final moved = p.join(root.path, 'moved-data');
      await Directory(previous).rename(moved);
      const unrelated =
          r'HKCU\Software\Microsoft\Edge\NativeMessagingHosts\com.flsteamlua.store|';
      registry[unrelated] = 'unrelated-manifest.json';
      final relocated = StoreExtensionInstaller(
        executable: p.join(root.path, 'app', 'FlSteamLua.exe'),
        dataDirectory: moved,
        runner: (_, args) async {
          final value = args.contains('/v') ? args[args.indexOf('/v') + 1] : '';
          final entry = '${args[1]}|$value';
          if (args.first == 'query') {
            return ProcessResult(
              1,
              registry.containsKey(entry) ? 0 : 1,
              '    $value    REG_SZ    ${registry[entry]}\r\n',
              '',
            );
          }
          if (args.first == 'add') {
            registry[entry] = args[args.indexOf('/d') + 1];
          }
          return ProcessResult(1, 0, '', '');
        },
      );
      await relocated.relocateRegistration(previous);
      expect(registry['$key|path'], p.join(moved, 'steam', 'steam-store.crx'));
      expect(
        registry[r'HKCU\Software\Google\Chrome\NativeMessagingHosts\com.flsteamlua.store|'],
        p.join(moved, 'native-host', 'manifest.json'),
      );
      expect(registry[unrelated], 'unrelated-manifest.json');
    },
  );

  test(
    'install, update and uninstall only own the deployed extension',
    () async {
      registry['unrelated|path'] = 'keep';
      expect(await installer.isSteamRegistered(), isFalse);
      await installer.installSteam();
      expect(await installer.isSteamRegistered(), isTrue);
      expect(await installer.isNativeHostRegistered(), isTrue);
      final deployed = registry['$key|path']!;
      expect(await File(deployed).readAsString(), 'fixture');
      expect(p.isWithin(installer.dataDirectory, deployed), isTrue);
      final hostManifest = File(
        p.join(installer.dataDirectory, 'native-host', 'manifest.json'),
      );
      final host = jsonDecode(await hostManifest.readAsString()) as Map;
      expect(host['name'], 'com.flsteamlua.store');
      expect(host['path'], p.join(root.path, 'app', 'store_native_host.exe'));
      expect(host['allowed_origins'], ['chrome-extension://$id/']);
      await installer.installSteam();
      expect(registry['$key|path'], deployed);
      await installer.uninstallSteam();
      expect(await installer.isSteamRegistered(), isFalse);
      expect(await installer.isNativeHostRegistered(), isFalse);
      expect(await File(deployed).exists(), isFalse);
      expect(registry, {'unrelated|path': 'keep'});
    },
  );

  test('uninstall preserves a registration now owned by another path', () async {
    await installer.installSteam();
    registry['$key|path'] = r'C:\Other\extension.crx';
    expect(await installer.isSteamRegistered(), isFalse);
    await installer.uninstallSteam();
    expect(registry['$key|path'], r'C:\Other\extension.crx');
    expect(calls.where((c) => c.first == 'delete').map((c) => c[1]), [
      r'HKCU\Software\Google\Chrome\NativeMessagingHosts\com.flsteamlua.store',
    ]);
  });

  test(
    'uninstall removes its CRX registration when host registration is absent',
    () async {
      await installer.installSteam();
      registry.remove(
        r'HKCU\Software\Google\Chrome\NativeMessagingHosts\com.flsteamlua.store|',
      );
      expect(await installer.isSteamRegistered(), isTrue);
      expect(await installer.isNativeHostRegistered(), isFalse);
      await installer.uninstallSteam();
      expect(registry.containsKey('$key|path'), isFalse);
      expect(registry, isEmpty);
    },
  );

  test('repairs a legacy receipt that has no public key', () async {
    await installer.installSteam();
    await File(
      p.join(installer.dataDirectory, 'steam', 'steam-store.json'),
    ).writeAsString(jsonEncode({'id': id, 'version': '1.0.0'}));

    expect(await installer.isSteamRegistered(), isTrue);
    expect(await installer.hasSteamDeployment(), isTrue);
    await installer.installSteam();
    expect(await installer.isSteamRegistered(), isTrue);

    await installer.uninstallSteam();
    expect(registry, isEmpty);
  });

  test(
    'uninstalls a deployment with unreadable receipt using current package identity',
    () async {
      await installer.installSteam();
      await File(
        p.join(installer.dataDirectory, 'steam', 'steam-store.json'),
      ).writeAsString('{broken json');

      expect(await installer.hasSteamDeployment(), isTrue);
      await installer.uninstallSteam();

      expect(registry, isEmpty);
      expect(await installer.hasSteamDeployment(), isFalse);
    },
  );

  test(
    'Steam uninstall keeps the shared Chrome host for its browser copy',
    () async {
      const hostKey =
          r'HKCU\Software\Google\Chrome\NativeMessagingHosts\com.flsteamlua.store|';
      await installer.installSteam();
      await installer.prepareBrowser(StoreBrowser.chrome);
      final hostManifestPath = registry[hostKey]!;

      await installer.uninstallSteam();

      expect(await installer.isBrowserPrepared(StoreBrowser.chrome), isTrue);
      expect(registry[hostKey], hostManifestPath);
      expect(await File(hostManifestPath).exists(), isTrue);
      expect(
        await File(p.join(root.path, 'app', 'store_native_host.exe')).exists(),
        isTrue,
      );
      final host =
          jsonDecode(await File(hostManifestPath).readAsString()) as Map;
      expect(host['allowed_origins'], ['chrome-extension://$id/']);

      await installer.removeBrowserFiles(StoreBrowser.chrome);
      expect(registry.containsKey(hostKey), isFalse);
      expect(await File(hostManifestPath).exists(), isFalse);
    },
  );

  test('does not replace a native host registered to another manifest', () async {
    const foreignManifest = r'C:\Other\native-host.json';
    const hostKey =
        r'HKCU\Software\Google\Chrome\NativeMessagingHosts\com.flsteamlua.store';
    registry['$hostKey|'] = foreignManifest;
    await expectLater(installer.installSteam(), throwsA(isA<StateError>()));
    expect(registry['$hostKey|'], foreignManifest);
    expect(registry.containsKey('$key|path'), isFalse);
    expect(
      await Directory(p.join(installer.dataDirectory, 'steam')).exists(),
      isFalse,
    );
    expect(
      await File(
        p.join(installer.dataDirectory, 'native-host', 'manifest.json'),
      ).exists(),
      isFalse,
    );
  });

  test(
    'failed version write remains removable and does not report success',
    () async {
      failValue = 'version';
      await expectLater(
        installer.installSteam(),
        throwsA(isA<ProcessException>()),
      );
      await installer.uninstallSteam();
      expect(registry, isEmpty);
    },
  );

  test(
    'rejects an invalid metadata id before writing any registry key',
    () async {
      await File(
        p.join(installer.bundleDirectory, 'steam-store.json'),
      ).writeAsString(jsonEncode({'id': r'..\Other', 'version': '1.0.0'}));
      await expectLater(installer.installSteam(), throwsFormatException);
      expect(calls, isEmpty);
    },
  );

  test('browser files and removal are isolated per target', () async {
    await installer.prepareBrowser(StoreBrowser.chrome);
    await installer.prepareBrowser(StoreBrowser.edge);
    final metadata =
        jsonDecode(
              await File(
                p.join(installer.bundleDirectory, 'steam-store.json'),
              ).readAsString(),
            )
            as Map;
    final chromeManifest =
        jsonDecode(
              await File(
                p.join(
                  installer.browserDirectory(StoreBrowser.chrome),
                  'manifest.json',
                ),
              ).readAsString(),
            )
            as Map;
    expect(chromeManifest['key'], metadata['publicKey']);
    await installer.removeBrowserFiles(StoreBrowser.chrome);
    expect(await installer.isBrowserPrepared(StoreBrowser.chrome), isFalse);
    expect(await installer.isBrowserPrepared(StoreBrowser.edge), isTrue);
    expect(
      await File(
        p.join(installer.bundleDirectory, 'steam-store', 'store.js'),
      ).exists(),
      isTrue,
    );
    expect(
      registry[r'HKCU\Software\Google\Chrome\NativeMessagingHosts\com.flsteamlua.store|'],
      isNull,
    );
    expect(
      registry[r'HKCU\Software\Microsoft\Edge\NativeMessagingHosts\com.flsteamlua.store|'],
      p.join(installer.dataDirectory, 'native-host', 'manifest.json'),
    );
  });

  test(
    'opens the selected browser manager with a separate URL argument',
    () async {
      final exe = File(p.join(root.path, '浏览器 目录', 'msedge.exe'));
      await exe.parent.create();
      await exe.writeAsString('fixture');
      registry[r'HKCU\Software\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe|'] =
          exe.path;
      expect(await installer.openBrowserManager(StoreBrowser.edge), isTrue);
      expect(launched, [exe.path, 'edge://extensions/']);
      expect(await installer.openBrowserManager(StoreBrowser.chrome), isFalse);
    },
  );
}
