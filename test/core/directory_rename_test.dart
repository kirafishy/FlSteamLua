import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:fl_steam_lua/core/directory_rename.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart';

void main() {
  late Directory temp;
  late Directory source;
  late String destination;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('flsteam-rename-');
    source = await Directory(p.join(temp.path, 'stage')).create();
    await File(p.join(source.path, 'save.dat')).writeAsString('progress');
    destination = p.join(temp.path, 'restored');
  });

  tearDown(() async {
    await temp.delete(recursive: true);
  });

  test(
    'Windows directory sharing lock reproduces restore rename denial',
    () async {
      final release = _lockDirectory(source);
      try {
        await expectLater(
          source.rename(destination),
          throwsA(
            isA<FileSystemException>().having(
              (error) => error.osError?.errorCode,
              'Windows sharing error',
              anyOf(5, 32, 33),
            ),
          ),
        );
        expect(await source.exists(), isTrue);
        expect(await Directory(destination).exists(), isFalse);
      } finally {
        release();
      }
    },
    skip: !Platform.isWindows,
  );

  test(
    'directory promotion succeeds after a temporary sharing lock is released',
    () async {
      final release = _lockDirectory(source);
      final timer = Timer(const Duration(milliseconds: 60), release);
      try {
        final restored = await renameDirectoryWithRetry(source, destination);
        expect(restored.path, destination);
        expect(await source.exists(), isFalse);
        expect(
          await File(p.join(destination, 'save.dat')).readAsString(),
          'progress',
        );
      } finally {
        timer.cancel();
        release();
      }
    },
    skip: !Platform.isWindows,
  );

  test(
    'persistent sharing lock fails and preserves the original directory',
    () async {
      final release = _lockDirectory(source);
      try {
        await expectLater(
          renameDirectoryWithRetry(source, destination),
          throwsA(
            isA<FileSystemException>().having(
              (error) => error.osError?.errorCode,
              'Windows sharing error',
              anyOf(5, 32, 33),
            ),
          ),
        );
        expect(
          await File(p.join(source.path, 'save.dat')).readAsString(),
          'progress',
        );
        expect(await Directory(destination).exists(), isFalse);
      } finally {
        release();
      }
    },
    skip: !Platform.isWindows,
  );

  test('missing source fails without creating a destination', () async {
    final missing = Directory(p.join(temp.path, 'missing'));
    await expectLater(
      renameDirectoryWithRetry(missing, destination),
      throwsA(isA<FileSystemException>()),
    );
    expect(await Directory(destination).exists(), isFalse);
  });
}

void Function() _lockDirectory(Directory directory) {
  final path = directory.path.toNativeUtf16();
  final int handle;
  try {
    handle = CreateFile(
      path,
      GENERIC_READ,
      FILE_SHARE_READ | FILE_SHARE_WRITE,
      nullptr,
      OPEN_EXISTING,
      FILE_FLAG_BACKUP_SEMANTICS,
      0,
    );
  } finally {
    calloc.free(path);
  }
  if (handle == INVALID_HANDLE_VALUE) {
    throw StateError('CreateFile failed with Windows error ${GetLastError()}');
  }
  var closed = false;
  return () {
    if (!closed) {
      closed = true;
      CloseHandle(handle);
    }
  };
}
