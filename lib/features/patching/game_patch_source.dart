import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../core/app_paths.dart';
import '../../core/download_manager.dart';
import '../../core/task_center.dart';

enum GamePatchKind { vm, v38, fix, crack, vbs, vns }

extension GamePatchKindBehavior on GamePatchKind {
  bool get isConfigurationScript =>
      this == GamePatchKind.vbs || this == GamePatchKind.vns;
}

class GamePatchOption {
  const GamePatchOption({
    required this.kind,
    required this.url,
    this.buildId,
    this.manifestIds = const {},
  });

  final GamePatchKind kind;
  final Uri url;
  final String? buildId;
  final Map<int, String> manifestIds;

  String get suffix => switch (kind) {
    GamePatchKind.vm => buildId ?? 'vm',
    GamePatchKind.v38 => 'V38',
    GamePatchKind.fix => 'fix',
    GamePatchKind.crack => 'crack',
    _ => kind.name,
  };

  GamePatchOption withManifestIds(Map<int, String> values) => GamePatchOption(
    kind: kind,
    url: url,
    buildId: buildId,
    manifestIds: Map.unmodifiable(values),
  );
}

class GamePatchConfigurationScript {
  const GamePatchConfigurationScript({required this.kind, required this.url});

  final GamePatchKind kind;
  final Uri url;

  String get suffix => kind == GamePatchKind.vbs ? 'VBS' : 'VNS';
}

class GamePatchCatalog {
  const GamePatchCatalog({
    this.patches = const [],
    this.configurationScripts = const [],
  });

  final List<GamePatchOption> patches;
  final List<GamePatchConfigurationScript> configurationScripts;

  bool get isEmpty => patches.isEmpty && configurationScripts.isEmpty;
}

class GamePatchTable {
  const GamePatchTable({
    this.patches = const {},
    this.scripts = const {},
    this.vbs,
    this.vns,
  });

  final Map<int, List<GamePatchOption>> patches;
  final Map<int, List<GamePatchConfigurationScript>> scripts;
  final GamePatchConfigurationScript? vbs;
  final GamePatchConfigurationScript? vns;

  List<GamePatchOption> forApp(int appId) => patches[appId] ?? const [];

  GamePatchCatalog catalogForApp(int appId) {
    final appPatches = forApp(appId);
    final hasVirtualMachinePatch = appPatches.any(
      (patch) => patch.kind == GamePatchKind.vm,
    );
    final appScripts = scripts[appId] ?? const [];
    final configurationScripts = <GamePatchConfigurationScript>[
      if (hasVirtualMachinePatch) ?vbs,
      ?vns,
      ...appScripts.where(
        (script) => script.kind != GamePatchKind.vbs || hasVirtualMachinePatch,
      ),
    ];
    final seen = <GamePatchKind>{};
    return GamePatchCatalog(
      patches: appPatches,
      configurationScripts: [
        for (final script in configurationScripts)
          if (seen.add(script.kind)) script,
      ],
    );
  }
}

class GamePatchDownloadResult {
  const GamePatchDownloadResult({
    required this.archivePath,
    required this.bytes,
    required this.sha256Digest,
  });

  final String archivePath;
  final int bytes;
  final String sha256Digest;
}

final _archivePromotions = <String, Future<void>>{};

String patchArchiveExtension(String path) {
  final lower = path.toLowerCase();
  final volume = RegExp(
    r'(\.part\d+\.rar|\.\d{3}|\.z\d+|\.r\d+)$',
  ).firstMatch(lower);
  if (volume != null) return volume[0]!;
  if (lower.endsWith('.tar.gz')) return '.tar.gz';
  final extension = p.extension(lower);
  return RegExp(r'^\.[a-z0-9]+$').hasMatch(extension) ? extension : '.bin';
}

/// A content-addressed archive is published once, even when independent
/// catalogue and inventory callers finish the same download together.
Future<File> retainPatchArchive(
  File received,
  File destination, {
  required String sha256Digest,
}) {
  final key = p.normalize(p.absolute(destination.path)).toLowerCase();
  final result = (_archivePromotions[key] ?? Future<void>.value()).then((
    _,
  ) async {
    await destination.parent.create(recursive: true);
    if (await destination.exists() &&
        (await sha256.bind(destination.openRead()).first).toString() ==
            sha256Digest) {
      return destination;
    }
    return received.rename(destination.path);
  });
  final tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
  _archivePromotions[key] = tail;
  return result.whenComplete(() {
    if (identical(_archivePromotions[key], tail)) {
      _archivePromotions.remove(key);
    }
  });
}

class GamePatchSourceService {
  GamePatchSourceService({required this.paths, http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  static const defaultUrls = [
    'https://pan.qzyun.net/f/d/6oE4UD/VM.txt',
    'https://gitee.com/biaogeNB/SteamToolbox/raw/master/VM.txt',
  ];
  static const manifestVirtualMachineUrls = [
    'https://pan.qzyun.net/f/d/AlOXie/manifest_VM.json',
    'https://gitee.com/biaogeNB/SteamToolbox/raw/master/manifest_VM.json',
  ];
  static const manifestIdsUrls = [
    'https://pan.qzyun.net/f/d/Zv1wHX/manifest_ids.json',
    'https://gitee.com/biaogeNB/SteamToolbox/raw/master/manifest_ids.json',
  ];
  static const _maxDownloadBytes = 1024 * 1024 * 1024;

  final AppPaths paths;
  final http.Client _client;
  final bool _ownsClient;
  late final DownloadManager _downloads = DownloadManager(_client);

  Future<GamePatchCatalog> loadCatalog(
    int appId, {
    TaskContext? context,
  }) async {
    Object? lastError;
    GamePatchTable? table;
    for (final raw in defaultUrls) {
      context?.checkCancelled();
      try {
        context?.report('Loading patch source');
        final response = await _client
            .get(Uri.parse(raw), headers: const {'User-Agent': 'FlSteamLua'})
            .timeout(const Duration(seconds: 20));
        if (response.statusCode != 200) {
          throw HttpException('Patch source HTTP ${response.statusCode}');
        }
        table = parseVmText(response.body);
        break;
      } catch (error) {
        lastError = error;
      }
    }
    if (table == null) {
      if (lastError != null) {
        throw FormatException('Patch source unavailable: $lastError');
      }
      return const GamePatchCatalog();
    }

    var catalog = table.catalogForApp(appId);
    if (catalog.patches.isEmpty) return catalog;
    context?.checkCancelled();
    final manifests = await Future.wait([
      _loadManifestMap(manifestVirtualMachineUrls),
      _loadManifestMap(manifestIdsUrls),
    ]);
    final virtualMachineManifest = manifests.first[appId];
    if (catalog.patches.any((patch) => patch.kind == GamePatchKind.vm) &&
        virtualMachineManifest != null) {
      catalog = GamePatchCatalog(
        patches: [
          for (final patch in catalog.patches)
            patch.kind == GamePatchKind.vm
                ? patch.withManifestIds(virtualMachineManifest)
                : patch,
        ],
        configurationScripts: catalog.configurationScripts,
      );
    }
    final v38Manifest = manifests.last[appId];
    if (catalog.patches.any((patch) => patch.kind == GamePatchKind.v38) &&
        v38Manifest != null) {
      catalog = GamePatchCatalog(
        patches: [
          for (final patch in catalog.patches)
            patch.kind == GamePatchKind.v38
                ? patch.withManifestIds(v38Manifest)
                : patch,
        ],
        configurationScripts: catalog.configurationScripts,
      );
    }
    context?.report('Patch source loaded', 1);
    return catalog;
  }

  static GamePatchTable parseVmText(String text) {
    final patches = <int, List<GamePatchOption>>{};
    final scripts = <int, List<GamePatchConfigurationScript>>{};
    GamePatchConfigurationScript? vbs;
    GamePatchConfigurationScript? vns;
    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#') || line.startsWith('//')) {
        continue;
      }
      var separator = line.indexOf('：');
      if (separator < 0) separator = line.indexOf(':');
      if (separator <= 0) continue;
      final key = line.substring(0, separator).trim();
      final urlText = line.substring(separator + 1).trim();
      final url = Uri.tryParse(urlText);
      if (url == null ||
          (url.scheme != 'https' && url.scheme != 'http') ||
          url.host.isEmpty) {
        continue;
      }
      if (_same(key, 'VBS')) {
        vbs = GamePatchConfigurationScript(kind: GamePatchKind.vbs, url: url);
        continue;
      }
      if (_same(key, 'VNS')) {
        vns = GamePatchConfigurationScript(kind: GamePatchKind.vns, url: url);
        continue;
      }
      final dash = key.indexOf('-');
      if (dash <= 0) continue;
      final appId = int.tryParse(key.substring(0, dash));
      if (appId == null || appId <= 0) continue;
      var suffix = key.substring(dash + 1).trim();
      if (suffix.startsWith('-')) suffix = suffix.substring(1);
      if (_same(suffix, 'VBS') || _same(suffix, 'VNS')) {
        final kind = _same(suffix, 'VBS')
            ? GamePatchKind.vbs
            : GamePatchKind.vns;
        (scripts[appId] ??= []).add(
          GamePatchConfigurationScript(kind: kind, url: url),
        );
        continue;
      }
      final option = _optionForSuffix(suffix, url);
      if (option == null) continue;
      (patches[appId] ??= []).add(option);
    }
    return GamePatchTable(
      patches: patches,
      scripts: scripts,
      vbs: vbs,
      vns: vns,
    );
  }

  Future<GamePatchDownloadResult> downloadArchive(
    int appId,
    GamePatchOption option, {
    TaskContext? context,
    Directory? destinationDirectory,
  }) => _download(
    appId: appId,
    kind: option.kind,
    suffix: option.suffix,
    url: option.url,
    context: context,
    destinationDirectory: destinationDirectory,
  );

  Future<GamePatchDownloadResult> downloadConfigurationScript(
    int appId,
    GamePatchConfigurationScript script, {
    TaskContext? context,
    Directory? destinationDirectory,
  }) => _download(
    appId: appId,
    kind: script.kind,
    suffix: script.suffix,
    url: script.url,
    context: context,
    destinationDirectory: destinationDirectory,
  );

  Future<GamePatchDownloadResult> _download({
    required int appId,
    required GamePatchKind kind,
    required String suffix,
    required Uri url,
    required TaskContext? context,
    required Directory? destinationDirectory,
  }) async {
    final extension = _archiveExtension(url);
    final incomingRoot = paths.directory('downloads/patches/.incoming');
    if (destinationDirectory == null) {
      await incomingRoot.create(recursive: true);
    }
    final directory =
        destinationDirectory ?? await incomingRoot.createTemp('catalog-');
    final archive = File(
      p.join(
        directory.path,
        '$appId-${_safeSuffix('${kind.name}-$suffix')}.$extension',
      ),
    );
    try {
      var saved = await _downloads.file(
        url,
        archive,
        task: context,
        headers: const {'User-Agent': 'FlSteamLua'},
        receiveTimeout: const Duration(seconds: 60),
        maxBytes: _maxDownloadBytes,
        label: 'Downloading patch archive',
      );
      context?.checkCancelled();
      final digest = (await sha256.bind(saved.openRead()).first).toString();
      final bytes = await saved.length();
      if (destinationDirectory == null) {
        final immutable = File(
          paths.file('downloads/patches/archives/$digest.$extension'),
        );
        saved = await retainPatchArchive(
          saved,
          immutable,
          sha256Digest: digest,
        );
      }
      context?.report('Patch archive downloaded', 1);
      context?.setOutputPath(saved.path);
      return GamePatchDownloadResult(
        archivePath: saved.path,
        bytes: bytes,
        sha256Digest: digest,
      );
    } finally {
      if (destinationDirectory == null && await directory.exists()) {
        await directory.delete(recursive: true);
      }
    }
  }

  Future<Map<int, Map<int, String>>> _loadManifestMap(List<String> urls) async {
    for (final raw in urls) {
      try {
        final response = await _client
            .get(Uri.parse(raw), headers: const {'User-Agent': 'FlSteamLua'})
            .timeout(const Duration(seconds: 20));
        if (response.statusCode != 200) continue;
        return _parseManifestMap(response.body);
      } catch (_) {
        continue;
      }
    }
    return const {};
  }

  static Map<int, Map<int, String>> _parseManifestMap(String text) {
    final decoded = jsonDecode(text);
    if (decoded is! Map<String, dynamic>) return const {};
    final result = <int, Map<int, String>>{};
    for (final entry in decoded.entries) {
      final appId = int.tryParse(entry.key);
      final values = entry.value;
      if (appId == null || appId <= 0 || values is! List) continue;
      final manifests = <int, String>{};
      for (final value in values) {
        if (value is! String) continue;
        final separator = value.indexOf('_');
        if (separator <= 0 || separator == value.length - 1) continue;
        final depotId = int.tryParse(value.substring(0, separator));
        final manifestId = value.substring(separator + 1);
        if (depotId == null ||
            depotId <= 0 ||
            !RegExp(r'^[1-9]\d*$').hasMatch(manifestId)) {
          continue;
        }
        manifests[depotId] = manifestId;
      }
      if (manifests.isNotEmpty) result[appId] = manifests;
    }
    return result;
  }

  void close() {
    if (_ownsClient) _client.close();
  }

  static bool _same(String value, String expected) =>
      value.toUpperCase() == expected.toUpperCase();

  static GamePatchOption? _optionForSuffix(String suffix, Uri url) {
    final normalized = suffix.toLowerCase();
    if (normalized.startsWith('v38')) {
      return GamePatchOption(kind: GamePatchKind.v38, url: url);
    }
    if (normalized.startsWith('fix')) {
      return GamePatchOption(kind: GamePatchKind.fix, url: url);
    }
    if (normalized.startsWith('crack')) {
      return GamePatchOption(kind: GamePatchKind.crack, url: url);
    }
    if (RegExp(r'^\d+$').hasMatch(suffix)) {
      return GamePatchOption(kind: GamePatchKind.vm, url: url, buildId: suffix);
    }
    return null;
  }

  static String _archiveExtension(Uri url) {
    return patchArchiveExtension(url.path).substring(1);
  }

  static String _safeSuffix(String suffix) =>
      suffix.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
}
