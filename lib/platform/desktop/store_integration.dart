import 'dart:io';

import 'package:path/path.dart' as p;

import 'startup_registration.dart';

/// The current user's Steam store links open this copy of FlSteamLua.
class StoreIntegration {
  StoreIntegration({DesktopProcessRunner? runner, String? executable})
    : _runner = runner ?? ((exe, args) => Process.run(exe, args)),
      executable = executable ?? Platform.resolvedExecutable;

  final DesktopProcessRunner _runner;
  final String executable;
  static const _key = r'HKCU\Software\Classes\flsteamlua';
  static const _commandKey = '$_key\\shell\\open\\command';

  String get extensionDirectory =>
      p.join(p.dirname(executable), 'extensions', 'steam-store');

  String get _command => '"$executable" "%1"';

  Future<bool> hasExtension() =>
      File(p.join(extensionDirectory, 'manifest.json')).exists();

  Future<String?> _query(List<String> arguments) async {
    final result = await _runner('reg.exe', ['query', ...arguments]);
    if (result.exitCode == 1) return null;
    if (result.exitCode != 0) {
      throw ProcessException(
        'reg.exe',
        ['query', ...arguments],
        '${result.stderr}',
        result.exitCode,
      );
    }
    return result.stdout.toString();
  }

  Future<bool> _ownsCommand() async {
    final output = await _query([_commandKey, '/ve']);
    final command = output == null
        ? null
        : RegExp(
            r'REG_SZ[ \t]+(.+)$',
            multiLine: true,
          ).firstMatch(output)?.group(1)?.trim();
    return command?.toLowerCase() == _command.toLowerCase();
  }

  Future<bool> isEnabled() async {
    if (!await _ownsCommand()) return false;
    final output = await _query([_key, '/v', 'URL Protocol']);
    return output != null &&
        RegExp(
          r'^\s*URL Protocol\s+REG_SZ(?:\s|$)',
          multiLine: true,
        ).hasMatch(output);
  }

  Future<void> _write(List<String> arguments) async {
    final result = await _runner('reg.exe', arguments);
    if (result.exitCode != 0) {
      throw ProcessException(
        'reg.exe',
        arguments,
        '${result.stderr}',
        result.exitCode,
      );
    }
  }

  Future<void> setEnabled(bool enabled) async {
    if (!enabled) {
      if (await _ownsCommand()) await _write(['delete', _key, '/f']);
      return;
    }
    await _write([
      'add',
      _key,
      '/ve',
      '/t',
      'REG_SZ',
      '/d',
      'URL:FlSteamLua',
      '/f',
    ]);
    await _write([
      'add',
      _commandKey,
      '/ve',
      '/t',
      'REG_SZ',
      '/d',
      _command,
      '/f',
    ]);
    await _write([
      'add',
      _key,
      '/v',
      'URL Protocol',
      '/t',
      'REG_SZ',
      '/d',
      '',
      '/f',
    ]);
  }
}
