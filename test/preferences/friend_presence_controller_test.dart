import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/features/preferences/friend_presence_controller.dart';
import 'package:fl_steam_lua/features/preferences/friend_presence_settings.dart';
import 'package:flutter_test/flutter_test.dart';

class _PresenceSettings extends FriendPresenceSettings {
  final reads = <String>[];
  final writes = <(String, bool)>[];
  final pending = <String, Completer<bool>>{};
  bool enabled = true;
  Object? readError;

  @override
  Future<bool> read(String steamPath) async {
    reads.add(steamPath);
    final error = readError;
    if (error != null) throw error;
    final work = pending[steamPath];
    if (work != null) return work.future;
    return enabled;
  }

  @override
  Future<void> write(String steamPath, bool value) async {
    writes.add((steamPath, value));
    enabled = value;
  }
}

void main() {
  late _PresenceSettings settings;
  late FriendPresenceController controller;

  setUp(() {
    settings = _PresenceSettings();
    controller = FriendPresenceController(settings);
  });

  tearDown(() => controller.dispose());

  test(
    'unrelated updates reuse state and saves explicitly reread it',
    () async {
      await controller.load('Steam');
      await controller.load('Steam');
      expect(settings.reads, ['Steam']);
      expect(controller.enabled, isTrue);

      await controller.save(false);

      expect(settings.writes, [('Steam', false)]);
      expect(settings.reads, ['Steam', 'Steam']);
      expect(controller.enabled, isFalse);
      expect(controller.busy, isFalse);
      expect(controller.error, isNull);
    },
  );

  test('a directory change discards an older in-flight read', () async {
    final old = settings.pending['old'] = Completer<bool>();
    final firstRead = controller.load('old');
    settings.enabled = false;
    await controller.load('new');

    old.complete(true);
    await firstRead;

    expect(controller.enabled, isFalse);
    expect(settings.reads, ['old', 'new']);
  });

  test(
    'failed reads retain an error and explicit retry restores state',
    () async {
      settings.readError = const FileSystemException(
        'Unreadable configuration',
      );
      await controller.load('Steam');
      expect(controller.error, same(settings.readError));
      expect(controller.enabled, isNull);
      expect(controller.busy, isFalse);

      settings.readError = null;
      await controller.load('Steam', force: true);

      expect(settings.reads, ['Steam', 'Steam']);
      expect(controller.error, isNull);
      expect(controller.enabled, isTrue);
    },
  );

  test('an empty directory clears state without reading a file', () async {
    await controller.load('Steam');
    await controller.load('');

    expect(settings.reads, ['Steam']);
    expect(controller.enabled, isNull);
    expect(controller.error, isNull);
    expect(controller.busy, isFalse);
  });
}
