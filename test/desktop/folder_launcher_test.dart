import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/platform/desktop/folder_launcher.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/url_launcher');

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  test(
    'Windows folders bypass a stalled Shell call and detach Explorer',
    () async {
      final shellReply = Completer<bool>();
      var shellCalls = 0;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) {
        shellCalls++;
        return shellReply.future;
      });
      addTearDown(() => shellReply.complete(true));

      final starts = <(String, List<String>, ProcessStartMode)>[];
      final opened = await openFolder(
        r'C:\Games\测试 & space, #100%',
        startProcess: (executable, arguments, {required mode}) async {
          starts.add((executable, arguments, mode));
          return _DetachedProcess();
        },
      ).timeout(const Duration(seconds: 1));

      expect(opened, isTrue);
      expect(shellCalls, 0);
      expect(starts, hasLength(1));
      expect(starts.single.$1, 'explorer.exe');
      expect(starts.single.$2, [r'C:\Games\测试 & space, #100%']);
      expect(starts.single.$3, ProcessStartMode.detached);
    },
    skip: !Platform.isWindows,
  );

  test(
    'Windows directory URI paths reach Explorer without a trailing quote escape',
    () async {
      for (final path in [
        r'C:\',
        r'C:\Games\中文目录',
        r'C:\Games\a,b',
        r'\\server\share\Game Data',
        'C:\\Program Files (x86)\\Steam\\config\\stplug-in\\',
        'C:\\Games\\中文 & space\\',
      ]) {
        await openFolder(
          path,
          startProcess: (executable, arguments, {required mode}) async {
            expect(executable, 'explorer.exe');
            expect(arguments, [p.windows.normalize(path)]);
            expect(mode, ProcessStartMode.detached);
            return _DetachedProcess();
          },
        );
      }
    },
    skip: !Platform.isWindows,
  );

  test(
    'Explorer startup failures propagate without retrying the Shell plugin',
    () async {
      var shellCalls = 0;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        shellCalls++;
        return true;
      });
      final error = ProcessException('explorer.exe', const [], 'Cannot start');
      await expectLater(
        openFolder(
          r'C:\Games',
          startProcess: (executable, arguments, {required mode}) async {
            throw error;
          },
        ),
        throwsA(same(error)),
      );
      expect(shellCalls, 0);
    },
    skip: !Platform.isWindows,
  );
}

class _DetachedProcess implements Process {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw TestFailure('Do not wait for or use the detached Explorer process');
}
