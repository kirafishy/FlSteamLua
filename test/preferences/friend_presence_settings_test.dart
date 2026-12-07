import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/core/resource_coordinator.dart';
import 'package:fl_steam_lua/features/kernel/kernel_config.dart';
import 'package:fl_steam_lua/features/preferences/friend_presence_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory temporary;
  late Directory steam;
  late File config;
  late FriendPresenceSettings settings;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('friend-presence-test-');
    steam = await Directory.fromUri(temporary.uri.resolve('Steam/')).create();
    config = File.fromUri(steam.uri.resolve('opensteamtool.toml'));
    settings = FriendPresenceSettings();
  });

  tearDown(() async {
    await temporary.delete(recursive: true);
  });

  test(
    'missing file defaults enabled without creating configuration',
    () async {
      expect(await settings.read(steam.path), isTrue);
      expect(await config.exists(), isFalse);
    },
  );

  test('missing section or key defaults enabled', () async {
    for (final source in [
      '[cloud]\ndisplay = "none"\n',
      '[presence]\n# display = "none"\nother = false\n',
    ]) {
      await config.writeAsString(source);
      expect(await settings.read(steam.path), isTrue);
    }
  });

  test('reads section, key and known values case-insensitively', () async {
    for (final fixture in [
      ('[presence]\ndisplay = "none"\n', false),
      ('[PRESENCE] # note\n  DISPLAY = \'NoNe\' # hidden\n', false),
      ('[Presence]\nDisplay = "SpAcEwAr"\n', true),
      ('[cloud]\ndisplay = "none"\n[presence]\ndisplay = "spacewar"', true),
    ]) {
      await config.writeAsString(fixture.$1);
      expect(await settings.read(steam.path), fixture.$2);
    }
  });

  test('preserves UTF-8 BOM, CRLF, comments and all other values', () async {
    const source =
        '# \u4e2d\u6587\r\n'
        '[cloud]\r\n'
        'display = "none" # untouched\r\n'
        '[presence] # broadcast\r\n'
        '\tDISPLAY  =  "SPACEWAR"  # keep "quotes"\r\n'
        'title = "a#b"\r\n'
        '[other]\r\n'
        'display="spacewar"\r\n';
    final original = [0xef, 0xbb, 0xbf, ...utf8.encode(source)];
    await config.writeAsBytes(original);
    await settings.write(steam.path, false);
    expect(await config.readAsBytes(), [
      0xef,
      0xbb,
      0xbf,
      ...utf8.encode(source.replaceFirst('"SPACEWAR"', '"none"')),
    ]);
    expect(await File('${config.path}.bak').exists(), isFalse);
    expect(await settings.read(steam.path), isFalse);
  });

  test('concurrent presence and family edits preserve both settings in the same TOML', () async {
    const source =
        '# User configuration\r\n'
        '[presence]\r\n'
        "display = 'spacewar' # keep presence comment\r\n"
        '[family_share]\r\n'
        'enabled = false # keep family comment\r\n'
        'appids = [570]\r\n';
    final original = [0xef, 0xbb, 0xbf, ...utf8.encode(source)];
    await config.writeAsBytes(original);
    final familyStarted = Completer<void>();
    final releaseFamily = Completer<void>();
    final familyWrite = KernelConfig(steam.path).edit((text) async {
      familyStarted.complete();
      await releaseFamily.future;
      return KernelConfig.updateText(text, 'family_share', {
        'enabled': true,
        'appids': [570, 730],
      });
    });
    await familyStarted.future;
    final presenceQueued = Completer<void>();
    final scope = ResourceScope.file(config.path);
    void changed() {
      if (!presenceQueued.isCompleted &&
          ResourceCoordinator.shared.hasPending(scope)) {
        presenceQueued.complete();
      }
    }

    ResourceCoordinator.shared.addListener(changed);
    final presenceWrite = settings.write(steam.path, false);
    try {
      await presenceQueued.future.timeout(const Duration(seconds: 5));
      expect(await config.readAsBytes(), original);
    } finally {
      ResourceCoordinator.shared.removeListener(changed);
      releaseFamily.complete();
      await Future.wait([familyWrite, presenceWrite]);
    }

    final bytes = await config.readAsBytes();
    final text = utf8.decode(bytes);
    final saved = KernelConfig.decode(text);
    expect(saved['presence']['display'], 'none');
    expect(saved['family_share']['enabled'], isTrue);
    expect(saved['family_share']['appids'], [570, 730]);
    expect(bytes.take(3), [0xef, 0xbb, 0xbf]);
    expect(text, contains("display = 'none' # keep presence comment\r\n"));
    expect(text, contains('# keep family comment\r\n'));
    expect(text.replaceAll('\r\n', ''), isNot(contains('\n')));
    expect(
      (await steam.list().toList()).whereType<File>().map((file) => file.path),
      [config.path],
    );
  });

  test(
    'preserves literal quotes, inline comment and no final newline',
    () async {
      const source = "[presence]\n display='none'\t# keep # all";
      await config.writeAsString(source);
      await settings.write(steam.path, true);
      expect(
        await config.readAsString(),
        source.replaceFirst("'none'", "'spacewar'"),
      );
    },
  );

  test('inserts missing key before following section with CRLF', () async {
    const source = '[presence]\r\n# note\r\n[cloud]\r\ndisplay="none"\r\n';
    await config.writeAsString(source);
    await settings.write(steam.path, false);
    expect(
      await config.readAsString(),
      '[presence]\r\n# note\r\ndisplay = "none"\r\n'
      '[cloud]\r\ndisplay="none"\r\n',
    );
  });

  test(
    'appends missing section without changing existing final newline',
    () async {
      for (final ending in ['', '\n', '\r\n']) {
        final source =
            '[cloud]${ending.isEmpty ? '\n' : ending}'
            'enabled = false$ending';
        await config.writeAsString(source);
        await settings.write(steam.path, true);
        final result = await config.readAsString();
        expect(result, startsWith(source));
        expect(result, contains('[presence]'));
        expect(result, contains('display = "spacewar"'));
        expect(result.endsWith('\n'), ending.isNotEmpty);
        expect(await settings.read(steam.path), isTrue);
      }
    },
  );

  test('appends key to final section without a terminal newline', () async {
    await config.writeAsString('[presence]');
    await settings.write(steam.path, false);
    final newline = Platform.isWindows ? '\r\n' : '\n';
    expect(await config.readAsString(), '[presence]${newline}display = "none"');
  });

  test('creates absent file in existing directory without a backup', () async {
    await settings.write(steam.path, false);
    expect(await settings.read(steam.path), isFalse);
    expect(await File('${config.path}.bak').exists(), isFalse);
    expect(
      (await steam.list().toList()).map((entry) => entry.uri.pathSegments.last),
      ['opensteamtool.toml'],
    );
  });

  test(
    'presence edits preserve old backups without creating new history',
    () async {
      await config.writeAsString('[presence]\ndisplay="spacewar"\n');
      final existing = File('${config.path}.bak');
      await existing.writeAsString('existing user backup');
      await settings.write(steam.path, false);
      await settings.write(steam.path, true);
      expect(await existing.readAsString(), 'existing user backup');
      expect(await settings.read(steam.path), isTrue);
    },
  );

  test('rejects empty, missing and non-directory Steam paths', () async {
    for (final invalid in ['', '   ']) {
      await expectLater(settings.read(invalid), throwsArgumentError);
      await expectLater(settings.write(invalid, false), throwsArgumentError);
    }
    final missing = Directory.fromUri(temporary.uri.resolve('missing/'));
    final ordinaryFile = File.fromUri(temporary.uri.resolve('file'));
    await ordinaryFile.writeAsString('unchanged');
    for (final invalid in [missing.path, ordinaryFile.path]) {
      await expectLater(
        settings.read(invalid),
        throwsA(isA<FileSystemException>()),
      );
      await expectLater(
        settings.write(invalid, false),
        throwsA(isA<FileSystemException>()),
      );
    }
    expect(await missing.exists(), isFalse);
    expect(await ordinaryFile.readAsString(), 'unchanged');
  });

  test('invalid UTF-8 propagates and leaves existing file untouched', () async {
    await config.writeAsBytes([0xff]);
    await expectLater(settings.read(steam.path), throwsFormatException);
    await expectLater(settings.write(steam.path, true), throwsFormatException);
    expect(await config.readAsBytes(), [0xff]);
    expect(await File('${config.path}.bak').exists(), isFalse);
  });

  test('an old backup path does not block atomic presence edits', () async {
    const source = '[presence]\ndisplay = "spacewar"\n';
    await config.writeAsString(source);
    await Directory('${config.path}.bak').create();
    await settings.write(steam.path, false);
    expect(
      await config.readAsString(),
      source.replaceFirst('spacewar', 'none'),
    );
    expect(await Directory('${config.path}.bak').exists(), isTrue);
    expect(
      (await steam.list().toList()).whereType<File>().map((file) => file.path),
      [config.path],
    );
  });
}
