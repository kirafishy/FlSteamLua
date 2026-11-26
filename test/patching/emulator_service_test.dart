import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/patching/emulator_service.dart';
import 'package:fl_steam_lua/features/patching/patching_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temporary;
  late Directory game;
  late AppPaths paths;
  late SettingsStore settings;
  late PatchingService patching;
  late EmulatorService emulator;
  late http.Client client;
  late Map<String, List<int>> packages;

  PatchTarget target() =>
      PatchTarget(appId: 123, directory: game.path, gameVersion: '100');

  EmulatorRelease release(String path, String version, {String? digest}) =>
      EmulatorRelease(
        version: version,
        url: Uri.parse('https://example.test/$path'),
        filename: path,
        size: packages['/$path']!.length,
        sha256Digest: digest,
      );

  Future<Map<String, dynamic>> currentCache() async =>
      jsonDecode(
            await File(
              p.join(emulator.cacheDirectory, 'current.json'),
            ).readAsString(),
          )
          as Map<String, dynamic>;

  Future<Map<String, Uint8List>> originalGameFiles() async {
    final files = {
      'steam_api.dll': _pe(false, 1),
      p.join('Binaries', 'Win64', 'steam_api64.dll'): _pe(true, 2),
      p.join('launcher', 'steam_api.dll'): _pe(false, 3),
    };
    for (final entry in files.entries) {
      final file = File(p.join(game.path, entry.key));
      await file.parent.create(recursive: true);
      await file.writeAsBytes(entry.value);
    }
    return files;
  }

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('flsteam-emulator-');
    game = await Directory(p.join(temporary.path, 'game')).create();
    paths = AppPaths(p.join(temporary.path, 'app'));
    settings = SettingsStore(paths);
    patching = PatchingService(paths: paths, settings: settings);
    packages = {};
    client = MockClient((request) async {
      final bytes = packages[request.url.path];
      return bytes == null
          ? http.Response('Not found', 404)
          : http.Response.bytes(bytes, 200);
    });
    emulator = EmulatorService(
      paths: paths,
      patching: patching,
      client: client,
    );
  });

  tearDown(() async {
    emulator.close();
    client.close();
    settings.dispose();
    await temporary.delete(recursive: true);
  });

  test(
    'same release tag retains each content version and deploys the new one',
    () async {
      packages['/first.zip'] = _package(10);
      packages['/replacement.zip'] = _package(20);
      await originalGameFiles();
      await emulator.download(release('first.zip', 'same-tag'));
      final first = await currentCache();
      final firstObject = Directory(
        p.join(
          emulator.cacheDirectory,
          'objects',
          first['archiveSha256'] as String,
        ),
      );
      expect(
        first['archiveSha256'],
        sha256.convert(packages['/first.zip']!).toString(),
      );

      await emulator.download(release('replacement.zip', 'same-tag'));
      final second = await currentCache();
      expect(await emulator.installedVersion(), 'same-tag');
      expect(second['archiveSha256'], isNot(first['archiveSha256']));
      expect(
        await File(p.join(firstObject.path, 'steam_api.dll')).readAsBytes(),
        _pe(false, 10),
      );
      final installed = await patching.executeInstall(
        await emulator.prepareDeployment(target()),
      );
      expect(installed.installation.label, 'same-tag');
      expect(
        await File(p.join(game.path, 'steam_api.dll')).readAsBytes(),
        _pe(false, 20),
      );

      await emulator.download(release('replacement.zip', 'same-tag'));
      expect(
        await Directory(
          p.join(emulator.cacheDirectory, 'objects'),
        ).list().length,
        2,
      );
    },
  );

  test(
    'nested x86 and x64 targets can be selected and restored independently',
    () async {
      packages['/emulator.zip'] = _package(10);
      final original = await originalGameFiles();
      await emulator.download(release('emulator.zip', 'v1'));
      final candidates = await emulator.deploymentTargets(game.path);
      expect(candidates, unorderedEquals(original.keys));
      final selected = p.join('Binaries', 'Win64', 'steam_api64.dll');
      final plan = await emulator.prepareDeployment(
        target(),
        selectedFiles: [selected],
      );
      expect(plan.preview.replacedFiles, [selected]);
      final installed = await patching.executeInstall(plan);
      for (final entry in original.entries) {
        expect(
          await File(p.join(game.path, entry.key)).readAsBytes(),
          entry.key == selected ? _pe(true, 10) : entry.value,
        );
      }
      await patching.executeUninstall(
        await patching.prepareUninstall(target(), installed.installation.id),
      );
      expect(
        await File(p.join(game.path, selected)).readAsBytes(),
        original[selected],
      );
      await expectLater(
        emulator.prepareDeployment(
          target(),
          selectedFiles: ['missing/steam_api.dll'],
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'downloading newer cache does not change a prepared or deployed version',
    () async {
      packages['/one.zip'] = _package(10);
      packages['/two.zip'] = _package(20);
      packages['/three.zip'] = _package(30);
      final original = await originalGameFiles();
      await emulator.download(release('one.zip', 'v1'));
      final plan = await emulator.prepareDeployment(target());
      await emulator.download(release('two.zip', 'v2'));
      for (final entry in original.entries) {
        expect(
          await File(p.join(game.path, entry.key)).readAsBytes(),
          entry.value,
        );
      }
      await patching.executeInstall(plan);
      expect(await emulator.installedVersion(), 'v2');
      expect((await patching.installedPatches(game.path)).single.label, 'v1');
      await emulator.download(release('three.zip', 'v3'));
      expect(await emulator.installedVersion(), 'v3');
      for (final entry in original.entries) {
        expect(
          await File(p.join(game.path, entry.key)).readAsBytes(),
          _pe(p.basename(entry.key) == 'steam_api64.dll', 10),
        );
      }
      expect((await patching.installedPatches(game.path)).single.label, 'v1');
    },
  );

  test(
    'failed checksum or invalid PE cannot replace the current cache',
    () async {
      packages['/good.zip'] = _package(10);
      packages['/bad.zip'] = _package(20);
      packages['/bad-architecture.zip'] = _package(20, wrongX86: true);
      await emulator.download(release('good.zip', 'v1'));
      final before = await currentCache();
      await expectLater(
        emulator.download(release('bad.zip', 'v2', digest: '0' * 64)),
        throwsFormatException,
      );
      await expectLater(
        emulator.download(release('bad-architecture.zip', 'v2')),
        throwsFormatException,
      );
      expect(await currentCache(), before);
      expect(await emulator.installedVersion(), 'v1');
      expect(
        await paths.directory('downloads/goldberg').list().isEmpty,
        isTrue,
      );
    },
  );

  test(
    'independent services publish complete immutable cache objects concurrently',
    () async {
      packages['/emulator.zip'] = _package(10);
      final other = EmulatorService(
        paths: paths,
        patching: patching,
        client: client,
      );
      try {
        await Future.wait([
          emulator.download(release('emulator.zip', 'v1')),
          other.download(release('emulator.zip', 'v1')),
        ]);
        expect(await emulator.installedVersion(), 'v1');
        expect(
          await Directory(
            p.join(emulator.cacheDirectory, 'objects'),
          ).list().length,
          1,
        );
        await originalGameFiles();
        await patching.executeInstall(
          await emulator.prepareDeployment(target()),
        );
        expect(
          await File(p.join(game.path, 'steam_api.dll')).readAsBytes(),
          _pe(false, 10),
        );
      } finally {
        other.close();
      }
    },
  );
}

List<int> _package(int revision, {bool wrongX86 = false}) {
  final archive = Archive();
  for (final entry in {
    'release/x86/steam_api.dll': _pe(wrongX86, revision),
    'release/x64/steam_api64.dll': _pe(true, revision),
    'debug/steam_api.dll': _pe(false, 99),
  }.entries) {
    archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
  }
  return ZipEncoder().encode(archive);
}

Uint8List _pe(bool x64, int revision) {
  final bytes = Uint8List(0x400);
  final data = ByteData.sublistView(bytes);
  bytes[0] = 0x4d;
  bytes[1] = 0x5a;
  const pe = 0x80;
  data.setUint32(0x3c, pe, Endian.little);
  data.setUint32(pe, 0x4550, Endian.little);
  data.setUint16(pe + 4, x64 ? 0x8664 : 0x14c, Endian.little);
  data.setUint16(pe + 6, 1, Endian.little);
  final optionalSize = x64 ? 0xf0 : 0xe0;
  data.setUint16(pe + 20, optionalSize, Endian.little);
  data.setUint16(pe + 22, 0x2002, Endian.little);
  const optional = pe + 24;
  data.setUint16(optional, x64 ? 0x20b : 0x10b, Endian.little);
  data.setUint32(optional + 16, 0x1000, Endian.little);
  data.setUint32(optional + 32, 0x1000, Endian.little);
  data.setUint32(optional + 36, 0x200, Endian.little);
  data.setUint32(optional + 56, 0x2000, Endian.little);
  data.setUint32(optional + 60, 0x200, Endian.little);
  final section = optional + optionalSize;
  bytes.setAll(section, ascii.encode('.text'));
  data.setUint32(section + 8, 0x200, Endian.little);
  data.setUint32(section + 12, 0x1000, Endian.little);
  data.setUint32(section + 16, 0x200, Endian.little);
  data.setUint32(section + 20, 0x200, Endian.little);
  data.setUint32(section + 36, 0x60000020, Endian.little);
  bytes[0x200] = 0xc3;
  bytes[0x201] = revision;
  return bytes;
}
