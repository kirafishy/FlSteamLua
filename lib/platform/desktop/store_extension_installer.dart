import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../core/app_paths.dart';
import 'startup_registration.dart';

enum StoreBrowser {
  edge('msedge.exe', 'edge://extensions/'),
  chrome('chrome.exe', 'chrome://extensions/');

  const StoreBrowser(this.executable, this.managerUrl);
  final String executable;
  final String managerUrl;
}

typedef BrowserProcessLauncher =
    Future<void> Function(String executable, List<String> arguments);
typedef NativeHostTester =
    Future<void> Function(String executable, String extensionId, int appId);

class StoreExtensionInstaller {
  StoreExtensionInstaller({
    String? executable,
    String? dataDirectory,
    AppPaths? paths,
    DesktopProcessRunner? runner,
    BrowserProcessLauncher? launcher,
    NativeHostTester? nativeHostTester,
  }) : bundleDirectory = p.join(
         p.dirname(executable ?? Platform.resolvedExecutable),
         'extensions',
       ),
       _dataDirectoryOverride = dataDirectory,
       _paths = paths ?? AppPaths.platform(),
       _runner = runner ?? ((exe, args) => Process.run(exe, args)),
       _launcher = launcher ?? _launch,
       _nativeHostTester = nativeHostTester ?? _testNativeHost;

  final String bundleDirectory;
  final String? _dataDirectoryOverride;
  final AppPaths _paths;
  String get dataDirectory =>
      _dataDirectoryOverride ?? _paths.file('store-extension');
  final DesktopProcessRunner _runner;
  final BrowserProcessLauncher _launcher;
  final NativeHostTester _nativeHostTester;
  static const _registry = r'HKCU\Software\Google\Chrome\Extensions';
  static const _nativeHostName = 'com.flsteamlua.store';
  static const _chromeNativeHostRegistry =
      r'HKCU\Software\Google\Chrome\NativeMessagingHosts';
  static const _edgeNativeHostRegistry =
      r'HKCU\Software\Microsoft\Edge\NativeMessagingHosts';

  String get _steamDirectory => p.join(dataDirectory, 'steam');
  String get _installedPackage => p.join(_steamDirectory, 'steam-store.crx');
  File get _nativeHostManifest =>
      File(p.join(dataDirectory, 'native-host', 'manifest.json'));
  String get _nativeHostExecutable =>
      p.join(p.dirname(bundleDirectory), 'store_native_host.exe');
  String _nativeHostKey(String registry) => '$registry\\$_nativeHostName';
  File get _installedMetadata =>
      File(p.join(_steamDirectory, 'steam-store.json'));
  String browserDirectory(StoreBrowser browser) =>
      p.join(dataDirectory, browser.name);

  static Future<void> _launch(String exe, List<String> args) async {
    await Process.start(exe, args, mode: ProcessStartMode.detached);
  }

  Future<String?> _query(String key, String value) async {
    final args = [
      'query',
      key,
      if (value.isEmpty) '/ve' else ...['/v', value],
    ];
    final result = await _runner('reg.exe', args);
    if (result.exitCode == 1) return null;
    _check(result, args);
    return RegExp(
      r'REG_SZ[ \t]+(.+)$',
      multiLine: true,
    ).firstMatch(result.stdout.toString())?.group(1)?.trim();
  }

  void _check(ProcessResult result, List<String> args) {
    if (result.exitCode != 0) {
      throw ProcessException(
        'reg.exe',
        args,
        '${result.stderr}',
        result.exitCode,
      );
    }
  }

  Future<void> _write(List<String> args) async =>
      _check(await _runner('reg.exe', args), args);

  Future<({String id, String version, String? publicKey})> _metadata(
    File file,
  ) async {
    final json = jsonDecode(await file.readAsString());
    final publicKey = json is Map<String, dynamic> ? json['publicKey'] : null;
    if (json is! Map<String, dynamic> ||
        json['id'] is! String ||
        !RegExp(r'^[a-p]{32}$').hasMatch(json['id'] as String) ||
        json['version'] is! String ||
        !RegExp(r'^\d+(\.\d+){0,3}$').hasMatch(json['version'] as String) ||
        (publicKey != null && (publicKey is! String || publicKey.isEmpty))) {
      throw FormatException('Invalid extension package metadata', file.path);
    }
    return (
      id: json['id'] as String,
      version: json['version'] as String,
      publicKey: publicKey as String?,
    );
  }

  Future<({String id, String version, String publicKey})> _packageMetadata(
    File file,
  ) async {
    final metadata = await _metadata(file);
    final publicKey = metadata.publicKey;
    if (publicKey == null) {
      throw FormatException('Invalid extension package metadata', file.path);
    }
    return (id: metadata.id, version: metadata.version, publicKey: publicKey);
  }

  Future<bool> hasSteamPackage() async {
    if (!await File(p.join(bundleDirectory, 'steam-store.crx')).exists() ||
        !await File(p.join(bundleDirectory, 'steam-store.json')).exists() ||
        !await File(_nativeHostExecutable).exists()) {
      return false;
    }
    try {
      await _packageMetadata(File(p.join(bundleDirectory, 'steam-store.json')));
      return true;
    } on FormatException {
      return false;
    }
  }

  Future<bool> hasSteamDeployment() => Directory(_steamDirectory).exists();

  String _registryFor(StoreBrowser browser) => switch (browser) {
    StoreBrowser.chrome => _chromeNativeHostRegistry,
    StoreBrowser.edge => _edgeNativeHostRegistry,
  };

  Future<void> _writeNativeHostManifest(String extensionId) async {
    await _nativeHostManifest.parent.create(recursive: true);
    await _nativeHostManifest.writeAsString(
      JsonEncoder.withIndent('  ').convert({
        'name': _nativeHostName,
        'description': 'Open Steam games in FlSteamLua',
        'path': _nativeHostExecutable,
        'type': 'stdio',
        'allowed_origins': ['chrome-extension://$extensionId/'],
      }),
      flush: true,
    );
  }

  Future<void> _registerNativeHost(String registry, String extensionId) async {
    if (!await File(_nativeHostExecutable).exists()) {
      throw FileSystemException(
        'FlSteamLua native messaging host is missing',
        _nativeHostExecutable,
      );
    }
    final key = _nativeHostKey(registry);
    final registered = await _query(key, '');
    if (registered != null && !p.equals(registered, _nativeHostManifest.path)) {
      throw StateError('Another native messaging host owns this registration');
    }
    await _writeNativeHostManifest(extensionId);
    await _write([
      'add',
      key,
      '/ve',
      '/t',
      'REG_SZ',
      '/d',
      _nativeHostManifest.path,
      '/f',
    ]);
  }

  Future<bool> _isNativeHostRegistered(String registry) async {
    final registered = await _query(_nativeHostKey(registry), '');
    return registered != null &&
        p.equals(registered, _nativeHostManifest.path) &&
        await _nativeHostManifest.exists() &&
        await File(_nativeHostExecutable).exists();
  }

  Future<bool> isNativeHostRegistered() =>
      _isNativeHostRegistered(_chromeNativeHostRegistry);

  // Registration is observable here. Enabling belongs to Steam's own UI.
  Future<bool> isSteamRegistered() async {
    if (!await _installedMetadata.exists()) return false;
    final metadata = await _metadata(_installedMetadata);
    final registered = await _query('$_registry\\${metadata.id}', 'path');
    return registered != null && p.equals(registered, _installedPackage);
  }

  Future<void> relocateRegistration(String previousDirectory) async {
    if (!Platform.isWindows || p.equals(previousDirectory, dataDirectory)) {
      return;
    }
    final previousManifest = p.join(
      previousDirectory,
      'native-host',
      'manifest.json',
    );
    final metadata = await _readMetadataIfValid(_installedMetadata);
    if (metadata != null) {
      final key = '$_registry\\${metadata.id}';
      final registered = await _query(key, 'path');
      if (registered != null &&
          p.equals(
            registered,
            p.join(previousDirectory, 'steam', 'steam-store.crx'),
          )) {
        await _write([
          'add',
          key,
          '/v',
          'path',
          '/t',
          'REG_SZ',
          '/d',
          _installedPackage,
          '/f',
        ]);
      }
    }
    for (final registry in [
      _chromeNativeHostRegistry,
      _edgeNativeHostRegistry,
    ]) {
      final key = _nativeHostKey(registry);
      final registered = await _query(key, '');
      if (registered == null || !p.equals(registered, previousManifest)) {
        continue;
      }
      await _write([
        'add',
        key,
        '/ve',
        '/t',
        'REG_SZ',
        '/d',
        _nativeHostManifest.path,
        '/f',
      ]);
    }
  }

  Future<void> installSteam() async {
    final metadataFile = File(p.join(bundleDirectory, 'steam-store.json'));
    final metadata = await _packageMetadata(metadataFile);
    // Remove our older signing identity before replacing its receipt.
    final installedMetadata = await _readMetadataIfValid(_installedMetadata);
    if (installedMetadata != null && installedMetadata.id != metadata.id) {
      await uninstallSteam();
    }
    await _registerNativeHost(_chromeNativeHostRegistry, metadata.id);
    await Directory(_steamDirectory).create(recursive: true);
    await File(
      p.join(bundleDirectory, 'steam-store.crx'),
    ).copy(_installedPackage);
    await metadataFile.copy(_installedMetadata.path);
    final key = '$_registry\\${metadata.id}';
    await _write([
      'add',
      key,
      '/v',
      'path',
      '/t',
      'REG_SZ',
      '/d',
      _installedPackage,
      '/f',
    ]);
    await _write([
      'add',
      key,
      '/v',
      'version',
      '/t',
      'REG_SZ',
      '/d',
      metadata.version,
      '/f',
    ]);
  }

  Future<void> uninstallSteam() async {
    final metadata =
        await _readMetadataIfValid(_installedMetadata) ??
        await _readMetadataIfValid(
          File(p.join(bundleDirectory, 'steam-store.json')),
        );
    if (metadata != null) {
      final key = '$_registry\\${metadata.id}';
      final registered = await _query(key, 'path');
      if (registered != null && p.equals(registered, _installedPackage)) {
        await _write(['delete', key, '/f']);
      }
    }
    final directory = Directory(_steamDirectory);
    if (await directory.exists()) await directory.delete(recursive: true);
    if (metadata != null) {
      await _removeNativeHostRegistrationIfUnused(
        _chromeNativeHostRegistry,
        extensionId: metadata.id,
      );
    }
  }

  Future<({String id, String version, String? publicKey})?>
  _readMetadataIfValid(File file) async {
    if (!await file.exists()) return null;
    try {
      return await _metadata(file);
    } on FormatException {
      return null;
    }
  }

  Future<void> _removeNativeHostRegistrationIfUnused(
    String registry, {
    String? extensionId,
  }) async {
    final metadataFile = File(p.join(bundleDirectory, 'steam-store.json'));
    if (extensionId == null && await metadataFile.exists()) {
      extensionId = (await _metadata(metadataFile)).id;
    }
    final browser = registry == _edgeNativeHostRegistry
        ? StoreBrowser.edge
        : StoreBrowser.chrome;
    final browserCopyExists = await Directory(
      browserDirectory(browser),
    ).exists();
    final steamExtensionStillRegistered =
        extensionId != null &&
        registry == _chromeNativeHostRegistry &&
        await _query(
          '$_registry\\$extensionId',
          'path',
        ).then((value) => value != null && p.equals(value, _installedPackage));
    if (browserCopyExists || steamExtensionStillRegistered) return;

    final key = _nativeHostKey(registry);
    final registered = await _query(key, '');
    if (registered != null && p.equals(registered, _nativeHostManifest.path)) {
      await _write(['delete', key, '/f']);
    }

    final chromeRegistered = await _query(
      _nativeHostKey(_chromeNativeHostRegistry),
      '',
    );
    final edgeRegistered = await _query(
      _nativeHostKey(_edgeNativeHostRegistry),
      '',
    );
    if (chromeRegistered == null && edgeRegistered == null) {
      final hostDirectory = _nativeHostManifest.parent;
      if (await hostDirectory.exists()) {
        await hostDirectory.delete(recursive: true);
      }
    }
  }

  Future<bool> isBrowserPrepared(StoreBrowser browser) =>
      File(p.join(browserDirectory(browser), 'manifest.json')).exists();

  Future<void> prepareBrowser(StoreBrowser browser) async {
    final metadata = await _packageMetadata(
      File(p.join(bundleDirectory, 'steam-store.json')),
    );
    final source = Directory(p.join(bundleDirectory, 'steam-store'));
    final destination = Directory(browserDirectory(browser));
    await destination.create(recursive: true);
    await for (final file in source.list(recursive: true, followLinks: false)) {
      if (file is! File) continue;
      final target = File(
        p.join(destination.path, p.relative(file.path, from: source.path)),
      );
      await target.parent.create(recursive: true);
      await file.copy(target.path);
    }
    final manifestFile = File(p.join(destination.path, 'manifest.json'));
    final manifest =
        jsonDecode(await manifestFile.readAsString()) as Map<String, dynamic>;
    manifest['key'] = metadata.publicKey;
    await manifestFile.writeAsString(jsonEncode(manifest), flush: true);
    await _registerNativeHost(_registryFor(browser), metadata.id);
  }

  Future<String?> browserExecutable(StoreBrowser browser) async {
    for (final hive in ['HKCU', 'HKLM']) {
      final executable = await _query(
        '$hive\\Software\\Microsoft\\Windows\\CurrentVersion\\App Paths\\${browser.executable}',
        '',
      );
      if (executable != null && await File(executable).exists()) {
        return executable;
      }
    }
    return null;
  }

  Future<bool> openBrowserManager(StoreBrowser browser) async {
    final executable = await browserExecutable(browser);
    if (executable == null) return false;
    await _launcher(executable, [browser.managerUrl]);
    return true;
  }

  Future<void> removeBrowserFiles(StoreBrowser browser) async {
    final directory = Directory(browserDirectory(browser));
    if (await directory.exists()) await directory.delete(recursive: true);
    await _removeNativeHostRegistrationIfUnused(_registryFor(browser));
  }

  Future<void> testNativeHost({int appId = 620}) async {
    final metadata = await _metadata(
      File(p.join(bundleDirectory, 'steam-store.json')),
    );
    await _nativeHostTester(_nativeHostExecutable, metadata.id, appId);
  }

  static Future<void> _testNativeHost(
    String executable,
    String extensionId,
    int appId,
  ) async {
    if (appId <= 0 || appId > 0xffffffff) {
      throw ArgumentError.value(appId, 'appId');
    }
    final process = await Process.start(executable, [
      'chrome-extension://$extensionId/',
    ]);
    final responseBytes = <int>[];
    final stdout = process.stdout.listen(responseBytes.addAll).asFuture<void>();
    final stderr = process.stderr.drain<void>();
    final payload = utf8.encode(jsonEncode({'appId': appId}));
    final header = ByteData(4)..setUint32(0, payload.length, Endian.little);
    process.stdin
      ..add(header.buffer.asUint8List())
      ..add(payload);
    await process.stdin.close();
    final exitCode = await process.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        process.kill();
        throw TimeoutException('Native host did not exit');
      },
    );
    await Future.wait([stdout, stderr]);
    if (exitCode != 0 || responseBytes.length < 4) {
      throw ProcessException(executable, [], 'Native host failed', exitCode);
    }
    final responseLength = ByteData.sublistView(
      Uint8List.fromList(responseBytes),
    ).getUint32(0, Endian.little);
    if (responseBytes.length != 4 + responseLength) {
      throw const FormatException('Invalid native host response length');
    }
    final response = utf8.decode(
      responseBytes.skip(4).take(responseLength).toList(),
    );
    if (response != '{"ok":true}') {
      throw ProcessException(executable, [], 'Native host rejected request');
    }
  }
}
