import 'dart:io';

import 'package:fl_steam_lua/features/cloud/cloud_worker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory directory;

  setUp(() async {
    final root = await Directory(
      p.join(Directory.current.path, '.temp', 'cloud-worker-result-test'),
    ).create(recursive: true);
    directory = await root.createTemp();
  });

  tearDown(() async => directory.delete(recursive: true));

  test('file provider with a Steam session enables Steam760', () async {
    final fixture = File(p.join(directory.path, 'supported-provider.cmd'));
    await fixture.writeAsString(
      '@echo off\r\n'
      'echo {"success":true,"provider":"steam760","layout":"files",'
      '"requires_steam_session":true} > "%~3"\r\n'
      'exit /b 0\r\n',
    );
    final worker = CloudWorker(executable: fixture.path);
    addTearDown(worker.close);

    expect((await worker.probe('fixture')).steam760, isTrue);
  }, skip: !Platform.isWindows);

  test(
    'plugin without provider-info reports Steam760 as unsupported',
    () async {
      final fixture = File(p.join(directory.path, 'unsupported-command.cmd'));
      await fixture.writeAsString(
        '@echo off\r\n'
        'type nul > "%~3"\r\n'
        'echo Unknown command: provider-info 1>&2\r\n'
        'echo Usage: cloud_redirect --cli command 1>&2\r\n'
        'exit /b 1\r\n',
      );
      final worker = CloudWorker(executable: fixture.path);
      addTearDown(worker.close);

      expect((await worker.probe('fixture')).steam760, isFalse);
    },
    skip: !Platform.isWindows,
  );

  test(
    'plugin with provider-info but no Steam760 reports unsupported',
    () async {
      final fixture = File(p.join(directory.path, 'unsupported-provider.cmd'));
      await fixture.writeAsString(
        '@echo off\r\n'
        'echo {"success":false,"provider":"steam760","layout":"",'
        '"requires_steam_session":false,"error":"Unknown provider: steam760"}'
        ' > "%~3"\r\n'
        'exit /b 1\r\n',
      );
      final worker = CloudWorker(executable: fixture.path);
      addTearDown(worker.close);

      expect((await worker.probe('fixture')).steam760, isFalse);
    },
    skip: !Platform.isWindows,
  );

  for (final exitCode in [0, 23]) {
    test(
      'empty provider output reports worker diagnostics with exit $exitCode',
      () async {
        final fixture = File(p.join(directory.path, 'empty-result.cmd'));
        await fixture.writeAsString(
          '@echo off\r\n'
          'type nul > "%~3"\r\n'
          'echo fixture provider wrote no JSON 1>&2\r\n'
          'exit /b $exitCode\r\n',
        );
        final worker = CloudWorker(executable: fixture.path);
        addTearDown(worker.close);

        await expectLater(
          worker.probe('fixture'),
          throwsA(
            isA<ProcessException>()
                .having((error) => error.errorCode, 'exit code', exitCode)
                .having(
                  (error) => error.message,
                  'boundary error',
                  contains('returned an empty result'),
                )
                .having(
                  (error) => error.message,
                  'worker diagnostics',
                  contains('fixture provider wrote no JSON'),
                ),
          ),
        );
      },
      skip: !Platform.isWindows,
    );
  }
}
