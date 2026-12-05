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
          worker.providerInfo('fixture', 'steam760'),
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
