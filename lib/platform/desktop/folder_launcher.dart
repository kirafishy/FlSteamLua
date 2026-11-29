import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

typedef FolderProcessStarter =
    Future<Process> Function(
      String executable,
      List<String> arguments, {
      required ProcessStartMode mode,
    });

Future<bool> openFolder(
  String path, {
  FolderProcessStarter startProcess = Process.start,
}) async {
  if (Platform.isWindows) {
    // url_launcher calls ShellExecuteW on the window thread. Explorer can wait
    // for the Windows Shell without blocking our window when launched detached.
    // Directory URIs append a separator. Explorer interprets a quoted path
    // ending in a backslash incorrectly and falls back to Documents.
    await startProcess('explorer.exe', [
      p.windows.normalize(path),
    ], mode: ProcessStartMode.detached);
    return true;
  }
  return launchUrl(Uri.directory(path), mode: LaunchMode.externalApplication);
}
