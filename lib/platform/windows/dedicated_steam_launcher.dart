import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

typedef DedicatedSteamProcessRunner =
    Future<ProcessResult> Function(String executable, List<String> arguments);

class DedicatedSteamLaunchException implements Exception {
  const DedicatedSteamLaunchException(this.message);

  final String message;

  @override
  String toString() => message;
}

class DedicatedSteamLauncher {
  DedicatedSteamLauncher({
    DedicatedSteamProcessRunner? runner,
    String? executable,
  }) : _runner = runner ?? ((exe, args) => Process.run(exe, args)),
       executable = executable ?? Platform.resolvedExecutable;

  final DedicatedSteamProcessRunner _runner;
  final String executable;

  String get helperPath =>
      p.join(p.dirname(executable), 'dedicated_steam_launcher.exe');

  Future<void> prepare({
    required String steamRoot,
    required String kernelRoot,
  }) async {
    if (!Platform.isWindows) {
      throw UnsupportedError('Dedicated Steam launch requires Windows');
    }
    final steamExecutable = File(p.join(steamRoot, 'steam.exe'));
    final kernelDll = File(p.join(kernelRoot, 'OpenSteamTool.dll'));
    if (!await steamExecutable.exists()) {
      throw DedicatedSteamLaunchException(
        'Steam executable is missing: ${steamExecutable.path}',
      );
    }
    if (!await kernelDll.exists()) {
      throw DedicatedSteamLaunchException(
        'Kernel DLL is missing: ${kernelDll.path}',
      );
    }
    await Directory(kernelRoot).create(recursive: true);
    final config = File(p.join(kernelRoot, 'launch.ini'));
    final temporary = File(
      '${config.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    await temporary.writeAsString(
      '[FlSteamLua]\r\n'
      'SteamRoot=${steamRoot.replaceAll('\r', '').replaceAll('\n', '')}\r\n'
      'KernelRoot=${kernelRoot.replaceAll('\r', '').replaceAll('\n', '')}\r\n',
      encoding: utf8,
      flush: true,
    );
    try {
      await temporary.rename(config.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }

  Future<void> launch({
    required String steamRoot,
    required String kernelRoot,
  }) async {
    await prepare(steamRoot: steamRoot, kernelRoot: kernelRoot);
    final helper = File(helperPath);
    if (!await helper.exists()) {
      throw DedicatedSteamLaunchException(
        'Dedicated Steam launcher is missing: ${helper.path}',
      );
    }
    ProcessResult? lastResult;
    for (var attempt = 0; attempt < 2; attempt++) {
      await prepare(steamRoot: steamRoot, kernelRoot: kernelRoot);
      final result = await _runner(helper.path, ['--kernel-root', kernelRoot]);
      if (result.exitCode == 0) return;
      lastResult = result;
      if (attempt == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 750));
      }
    }
    final details = '${lastResult?.stdout}'.trim();
    final error = '${lastResult?.stderr}'.trim();
    throw DedicatedSteamLaunchException(
      [
        'Dedicated Steam launch failed (${lastResult?.exitCode ?? -1})',
        if (details.isNotEmpty) details,
        if (error.isNotEmpty) error,
      ].join(': '),
    );
  }
}
