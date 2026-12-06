import 'dart:io';

import 'package:path/path.dart' as p;

typedef DedicatedShortcutRunner =
    Future<ProcessResult> Function(
      String executable,
      List<String> arguments,
      Map<String, String> environment,
    );

class DedicatedSteamShortcut {
  DedicatedSteamShortcut({DedicatedShortcutRunner? runner})
    : _runner =
          runner ??
          ((executable, arguments, environment) => Process.run(
            executable,
            arguments,
            environment: {...Platform.environment, ...environment},
          ));

  final DedicatedShortcutRunner _runner;

  Future<void> refreshIfExists({
    required String appExecutable,
    required String kernelRoot,
  }) async {
    final result = await _runner('powershell.exe', [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      r"if (Test-Path -LiteralPath ([IO.Path]::Combine([Environment]::GetFolderPath('Desktop'), 'FlSteamLua Steam.lnk'))) { Write-Output 'exists' }",
    ], const {});
    if (result.exitCode != 0) {
      throw ProcessException(
        'powershell.exe',
        const [],
        '${result.stderr}',
        result.exitCode,
      );
    }
    if ('${result.stdout}'.trim() == 'exists') {
      await create(appExecutable: appExecutable, kernelRoot: kernelRoot);
    }
  }

  Future<void> remove() async {
    if (!Platform.isWindows) {
      throw UnsupportedError('Dedicated Steam shortcuts require Windows');
    }
    final result = await _runner('powershell.exe', [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      r'''
$ErrorActionPreference = 'Stop'
$desktop = [Environment]::GetFolderPath('Desktop')
$path = [IO.Path]::Combine($desktop, 'FlSteamLua Steam.lnk')
if (Test-Path -LiteralPath $path -PathType Leaf) {
  Remove-Item -LiteralPath $path -Force
}
''',
    ], const {});
    if (result.exitCode != 0) {
      throw ProcessException(
        'powershell.exe',
        const [],
        '${result.stderr}',
        result.exitCode,
      );
    }
  }

  Future<String> create({
    required String appExecutable,
    required String kernelRoot,
  }) async {
    if (!Platform.isWindows) {
      throw UnsupportedError('Dedicated Steam shortcuts require Windows');
    }
    final helper = File(
      p.join(p.dirname(appExecutable), 'dedicated_steam_launcher.exe'),
    );
    if (!await helper.exists()) {
      throw StateError('Dedicated Steam launcher is missing: ${helper.path}');
    }
    final script = r'''
$desktop = [Environment]::GetFolderPath('Desktop')
$path = [IO.Path]::Combine($desktop, 'FlSteamLua Steam.lnk')
$shell = New-Object -ComObject WScript.Shell
$shortcut = $shell.CreateShortcut($path)
$shortcut.TargetPath = $env:FLSTEAM_LAUNCHER_TARGET
$shortcut.Arguments = '--kernel-root "' + $env:FLSTEAM_LAUNCHER_ROOT + '"'
$shortcut.WorkingDirectory = $env:FLSTEAM_LAUNCHER_ROOT
$shortcut.IconLocation = "${env:FLSTEAM_APP_EXE},0"
$shortcut.Description = 'Launch Steam with the FlSteamLua dedicated kernel'
$shortcut.Save()
Write-Output $path
''';
    final result = await _runner(
      'powershell.exe',
      ['-NoProfile', '-NonInteractive', '-Command', script],
      {
        'FLSTEAM_LAUNCHER_TARGET': helper.path,
        'FLSTEAM_LAUNCHER_ROOT': kernelRoot,
        'FLSTEAM_APP_EXE': appExecutable,
      },
    );
    if (result.exitCode != 0) {
      throw ProcessException(
        'powershell.exe',
        const [],
        '${result.stderr}',
        result.exitCode,
      );
    }
    final path = '${result.stdout}'.trim();
    if (path.isEmpty) {
      throw StateError('Windows did not return the shortcut path');
    }
    return path;
  }
}
