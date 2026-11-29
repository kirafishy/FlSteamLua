import 'dart:io';

String steamAppRegistryPath(int appId) =>
    'Software\\Valve\\Steam\\Apps\\$appId';

typedef RegistryEditorProcessRunner =
    Future<ProcessResult> Function(String executable, List<String> arguments);

/// Selects the app's existing ticket key without creating or changing tickets.
Future<void> openSteamTicketRegistry(
  int appId, {
  required RegistryEditorProcessRunner runProcess,
}) async {
  if (!Platform.isWindows) {
    throw UnsupportedError('Registry Editor requires Windows');
  }
  Future<void> run(String executable, List<String> arguments) async {
    final result = await runProcess(executable, arguments);
    if (result.exitCode != 0) {
      throw ProcessException(
        executable,
        arguments,
        '${result.stderr}',
        result.exitCode,
      );
    }
  }

  await run('reg.exe', [
    'add',
    r'HKCU\Software\Microsoft\Windows\CurrentVersion\Applets\Regedit',
    '/v',
    'LastKey',
    '/t',
    'REG_SZ',
    '/d',
    'HKEY_CURRENT_USER\\${steamAppRegistryPath(appId)}',
    '/f',
  ]);
  // Shell launch allows Windows to show elevation if required. A separate
  // editor instance reads LastKey even when another Regedit window is open.
  await run('powershell.exe', [
    '-NoProfile',
    '-NonInteractive',
    '-Command',
    "Start-Process -FilePath regedit.exe -ArgumentList '/m' -ErrorAction Stop",
  ]);
}
