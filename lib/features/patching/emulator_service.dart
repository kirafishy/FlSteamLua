import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../core/app_paths.dart';
import '../../core/download_manager.dart';
import '../../core/task_center.dart';
import '../network/network_preferences.dart';
import 'patching_service.dart';

class EmulatorRelease {
  const EmulatorRelease({
    required this.version,
    required this.url,
    required this.filename,
    required this.size,
    this.sha256Digest,
  });
  final String version, filename;
  final Uri url;
  final int size;
  final String? sha256Digest;
}

class PeInspection {
  const PeInspection(this.is64Bit, this.entryPoint, this.sections);
  final bool is64Bit;
  final int entryPoint;
  final List<String> sections;
  bool get hasSteamStubSection => sections.contains('.bind');

  static PeInspection parse(Uint8List bytes) {
    if (bytes.length < 64 || bytes[0] != 0x4d || bytes[1] != 0x5a) {
      throw const FormatException('File is not a Windows PE executable');
    }
    final data = ByteData.sublistView(bytes);
    final pe = data.getUint32(0x3c, Endian.little);
    if (pe + 24 > bytes.length || data.getUint32(pe, Endian.little) != 0x4550) {
      throw const FormatException('Invalid PE signature');
    }
    final count = data.getUint16(pe + 6, Endian.little);
    final optionalSize = data.getUint16(pe + 20, Endian.little);
    final optional = pe + 24;
    if (optionalSize < 64 ||
        optional + optionalSize + count * 40 > bytes.length) {
      throw const FormatException('Truncated PE headers');
    }
    final magic = data.getUint16(optional, Endian.little);
    if (magic != 0x10b && magic != 0x20b) {
      throw const FormatException('Unsupported PE optional header');
    }
    final sections = <String>[];
    for (var i = 0; i < count; i++) {
      final offset = optional + optionalSize + i * 40;
      sections.add(
        ascii.decode(
          bytes
              .sublist(offset, offset + 8)
              .takeWhile((byte) => byte != 0)
              .toList(),
        ),
      );
      final rawSize = data.getUint32(offset + 16, Endian.little);
      final rawPointer = data.getUint32(offset + 20, Endian.little);
      if (rawPointer > bytes.length || rawSize > bytes.length - rawPointer) {
        throw const FormatException('PE section exceeds file size');
      }
    }
    return PeInspection(
      magic == 0x20b,
      data.getUint32(optional + 16, Endian.little),
      sections,
    );
  }
}

class EmulatorService {
  EmulatorService({
    required this.paths,
    required this.patching,
    http.Client? client,
  }) : client = client ?? NetworkHttpClient(settings: patching.settings),
       _ownsClient = client == null;
  final AppPaths paths;
  final PatchingService patching;
  final http.Client client;
  final bool _ownsClient;
  late final DownloadManager _downloads = DownloadManager(client);
  static Future<void> _cacheCommit = Future<void>.value();
  String get cacheDirectory => paths.file(p.join('cache', 'goldberg'));

  Future<EmulatorRelease> latestRelease() async {
    final response = await client
        .get(
          Uri.parse('https://api.github.com/repos/Detanup01/gbe_fork/releases'),
          headers: {
            'User-Agent': 'FlSteamLua',
            'Accept': 'application/vnd.github+json',
          },
        )
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw HttpException(
        'Goldberg release lookup returned HTTP ${response.statusCode}',
      );
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! List) {
      throw const FormatException('Invalid GitHub releases response');
    }
    for (final release in decoded) {
      if (release is! Map ||
          release['draft'] == true ||
          release['assets'] is! List) {
        continue;
      }
      for (final asset in release['assets'] as List) {
        if (asset is! Map || asset['name'] is! String) continue;
        final name = asset['name'] as String;
        if (!name.toLowerCase().startsWith('emu-win-release') ||
            !name.endsWith('.7z')) {
          continue;
        }
        final url = Uri.tryParse(
          asset['browser_download_url'] as String? ?? '',
        );
        if (url == null || url.scheme != 'https') {
          throw const FormatException('Invalid emulator download URL');
        }
        final digest = asset['digest'] as String?;
        return EmulatorRelease(
          version: release['tag_name'] as String,
          url: url,
          filename: name,
          size: asset['size'] as int,
          sha256Digest: digest?.startsWith('sha256:') == true
              ? digest!.substring(7)
              : null,
        );
      }
    }
    throw StateError('No Windows release emulator package found');
  }

  Future<void> download(EmulatorRelease release, {TaskContext? context}) async {
    if (release.size > 512 * 1024 * 1024) {
      throw const FormatException('Emulator package exceeds 512 MiB');
    }
    if (release.filename.isEmpty ||
        RegExp(r'[<>:"/\\|?*\x00-\x1f]').hasMatch(release.filename) ||
        release.filename.endsWith('.') ||
        release.filename.endsWith(' ')) {
      throw const FormatException('Invalid emulator package filename');
    }
    context?.checkCancelled();
    final downloadRoot = await paths
        .directory('downloads/goldberg')
        .create(recursive: true);
    final incoming = await downloadRoot.createTemp('incoming-');
    final archive = File(p.join(incoming.path, release.filename));
    try {
      await _downloads.file(
        release.url,
        archive,
        task: context,
        headers: const {'User-Agent': 'FlSteamLua'},
        receiveTimeout: const Duration(seconds: 60),
        expectedBytes: release.size > 0 ? release.size : null,
        maxBytes: 512 * 1024 * 1024,
        label: 'Downloading Goldberg',
      );
      final digest = (await sha256.bind(archive.openRead()).first).toString();
      if (release.sha256Digest != null &&
          digest != release.sha256Digest!.toLowerCase()) {
        throw const FormatException('Emulator SHA256 verification failed');
      }
      context?.checkCancelled();
      final files = await readArchiveFiles(archive.path);
      final x86 = _locateDll(files, false);
      final x64 = _locateDll(files, true);
      final root = cacheDirectory;
      final staging = await Directory(
        root,
      ).create(recursive: true).then((root) => root.createTemp('incoming-'));
      try {
        await File(
          p.join(staging.path, 'steam_api.dll'),
        ).writeAsBytes(x86, flush: true);
        await File(
          p.join(staging.path, 'steam_api64.dll'),
        ).writeAsBytes(x64, flush: true);
        await _publishCache(
          root,
          staging,
          _CachedEmulator(release.version, digest),
          context,
        );
      } finally {
        if (await staging.exists()) await staging.delete(recursive: true);
      }
      context?.setOutputPath(root);
    } finally {
      await incoming.delete(recursive: true);
    }
  }

  Future<String?> installedVersion() async => (await _currentCache())?.version;

  Future<_CachedEmulator?> _currentCache() async {
    final file = File(p.join(cacheDirectory, 'current.json'));
    if (!await file.exists()) return null;
    return _CachedEmulator.fromJson(
      jsonDecode(await file.readAsString(encoding: utf8)),
    );
  }

  static Future<void> _publishCache(
    String root,
    Directory staging,
    _CachedEmulator cached,
    TaskContext? context,
  ) {
    final commit = _cacheCommit.then((_) async {
      context?.checkCancelled();
      final object = Directory(p.join(root, 'objects', cached.archiveSha256));
      await object.parent.create(recursive: true);
      if (!await object.exists()) await staging.rename(object.path);
      final pointer = File(
        p.join(root, 'current-${DateTime.now().microsecondsSinceEpoch}.tmp'),
      );
      try {
        await pointer.writeAsString(
          jsonEncode(cached.toJson()),
          encoding: utf8,
          flush: true,
        );
        context?.checkCancelled();
        await pointer.rename(p.join(root, 'current.json'));
      } finally {
        if (await pointer.exists()) await pointer.delete();
      }
    });
    _cacheCommit = commit.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return commit;
  }

  Future<List<String>> deploymentTargets(
    String gameDirectory, {
    TaskContext? context,
  }) async {
    final targets = <String>[];
    await for (final entity in Directory(
      gameDirectory,
    ).list(recursive: true, followLinks: false)) {
      context?.checkCancelled();
      if (entity is! File) continue;
      final name = p.basename(entity.path).toLowerCase();
      if (name != 'steam_api.dll' && name != 'steam_api64.dll') continue;
      final inspection = PeInspection.parse(await entity.readAsBytes());
      if (inspection.is64Bit != (name == 'steam_api64.dll')) {
        throw FormatException(
          'Steam API architecture/name mismatch: ${entity.path}',
        );
      }
      targets.add(p.relative(entity.path, from: gameDirectory));
    }
    targets.sort();
    return targets;
  }

  Future<PatchInstallPlan> prepareDeployment(
    PatchTarget target, {
    List<String>? selectedFiles,
    TaskContext? context,
  }) async {
    final root = cacheDirectory;
    final cachedVersion = await _currentCache();
    if (cachedVersion == null) {
      throw StateError('Download Goldberg before deployment');
    }
    final candidates = await deploymentTargets(
      target.directory,
      context: context,
    );
    final selected = selectedFiles ?? candidates;
    if (selected.any((file) => !candidates.contains(file))) {
      throw const FormatException('Selected Steam API file is not in the game');
    }
    final targets = <String, Uint8List>{};
    final cached = <String, Uint8List>{};
    for (final relative in selected) {
      context?.checkCancelled();
      final name = p.basename(relative).toLowerCase();
      cached[name] ??= await File(
        p.join(root, 'objects', cachedVersion.archiveSha256, name),
      ).readAsBytes();
      final replacement = PeInspection.parse(cached[name]!);
      if (replacement.is64Bit != (name == 'steam_api64.dll')) {
        throw const FormatException('Cached emulator architecture mismatch');
      }
      targets[relative] = cached[name]!;
    }
    if (targets.isEmpty) {
      throw StateError(
        'No steam_api.dll or steam_api64.dll found in game directory',
      );
    }
    return patching.prepareFiles(
      target,
      targets,
      downloadId: 'goldberg',
      kind: 'goldberg',
      label: cachedVersion.version,
    );
  }

  Uint8List _locateDll(Map<String, Uint8List> files, bool x64) {
    final name = x64 ? 'steam_api64.dll' : 'steam_api.dll';
    final candidates =
        files.entries
            .where(
              (entry) =>
                  p.basename(entry.key).toLowerCase() == name &&
                  !entry.key.toLowerCase().contains('experimental') &&
                  !entry.key.toLowerCase().contains('debug'),
            )
            .toList()
          ..sort((a, b) => a.key.length.compareTo(b.key.length));
    for (final candidate in candidates) {
      if (PeInspection.parse(candidate.value).is64Bit == x64) {
        return candidate.value;
      }
    }
    throw FormatException('Emulator package is missing $name');
  }

  void close() {
    if (_ownsClient) client.close();
  }
}

class _CachedEmulator {
  const _CachedEmulator(this.version, this.archiveSha256);

  final String version;
  final String archiveSha256;

  Map<String, Object> toJson() => {
    'schemaVersion': 1,
    'version': version,
    'archiveSha256': archiveSha256,
  };

  factory _CachedEmulator.fromJson(Object? value) {
    if (value is! Map<String, dynamic> || value['schemaVersion'] != 1) {
      throw const FormatException('Invalid Goldberg cache metadata');
    }
    final version = value['version'];
    final digest = value['archiveSha256'];
    if (version is! String ||
        version.isEmpty ||
        digest is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(digest)) {
      throw const FormatException('Invalid Goldberg cache metadata');
    }
    return _CachedEmulator(version, digest);
  }
}
