import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../../core/download_manager.dart';
import '../../core/settings_store.dart';
import '../../core/task_center.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import '../achievements/binary_stats_schema.dart';
import '../network/network_preferences.dart';
import '../steam_protocol/steam_protocol_service.dart';
import 'goldberg_appinfo_codec.dart';
import 'goldberg_controller_codec.dart';
import 'goldberg_local_context.dart';
import 'goldberg_schema_codec.dart';
import 'patch_ini.dart';

enum GoldbergInfoKind {
  application,
  dlc,
  achievements,
  statistics,
  inventory,
  controllers,
  images,
  localConfiguration,
  interfaces,
}

enum GoldbergInfoStatus { complete, partial, unavailable, empty }

enum GoldbergInfoIssue { none, sourceUnavailable, invalidData, cached }

class GoldbergInfoPart {
  const GoldbergInfoPart(
    this.kind,
    this.status,
    this.count, {
    this.issue = GoldbergInfoIssue.none,
  });

  final GoldbergInfoKind kind;
  final GoldbergInfoStatus status;
  final int count;
  final GoldbergInfoIssue issue;
}

/// Generated definitions and image bytes remain in memory until explicitly saved.
class GoldbergGameInfoResult {
  const GoldbergGameInfoResult({
    required this.files,
    required this.assets,
    required this.parts,
  });

  final Map<String, String> files;
  final Map<String, Uint8List> assets;
  final List<GoldbergInfoPart> parts;

  bool get incomplete => parts.any(
    (part) =>
        part.status == GoldbergInfoStatus.partial ||
        part.status == GoldbergInfoStatus.unavailable,
  );
}

/// Collects game definitions through the application's own Steam transport.
/// Player stats, unlock times and inventory ownership are never exported.
class GoldbergGameInfoService {
  GoldbergGameInfoService({
    required this.settings,
    required this.steam,
    http.Client? client,
  }) : _client = client ?? NetworkHttpClient(settings: settings),
       _ownsClient = client == null;

  final SettingsStore settings;
  final SteamProtocolService steam;
  final http.Client _client;
  final bool _ownsClient;

  Future<GoldbergGameInfoResult> generate(
    int appId, {
    String language = 'english',
    GoldbergLocalContext? localContext,
    TaskContext? task,
  }) async {
    if (appId <= 0 || appId > 0xffffffff) {
      throw ArgumentError.value(appId, 'appId');
    }
    final texts = localizationsFor(settings.language);
    final files = <String, String>{'steam_appid.txt': '$appId\n'};
    final assets = <String, Uint8List>{};
    final parts = <GoldbergInfoPart>[];
    void report(String phase, double progress) =>
        task?.reportProgress(phase, progress);
    void entryProgress(
      String phase,
      int completed,
      int total,
      double start,
      double end,
    ) => report(
      texts.goldbergGenerateProgress(phase, completed, total),
      start + (end - start) * completed / total,
    );
    SteamAppInfo? app;
    task?.checkCancelled();
    task?.log(texts.goldbergGenerateApplication);
    report(texts.goldbergGenerateApplication, 0);
    try {
      app = await steam.getAppInfo(appId);
      final generated = GoldbergAppInfoCodec.appFiles(app, dlcNames: const {});
      files.addAll(generated);
      parts.add(
        GoldbergInfoPart(
          GoldbergInfoKind.application,
          generated.isEmpty
              ? GoldbergInfoStatus.empty
              : GoldbergInfoStatus.complete,
          generated.length,
        ),
      );
    } on TaskCancelled {
      rethrow;
    } on Exception catch (error) {
      parts.add(_failed(GoldbergInfoKind.application, error));
    }
    task?.checkCancelled();
    report(texts.goldbergGenerateApplication, .1);

    GoldbergLocalData? local;
    Object? localFailure;
    if (localContext != null) {
      report(texts.goldbergGenerateLocalConfiguration, .1);
      try {
        local = await GoldbergLocalReader.read(
          appId,
          localContext,
          relatedAppIds: app == null
              ? const <int>{}
              : GoldbergAppInfoCodec.dlcIds(app),
          task: task,
        );
      } on TaskCancelled {
        rethrow;
      } on Exception catch (error) {
        localFailure = error;
      }
    }
    task?.checkCancelled();
    report(texts.goldbergGenerateLocalConfiguration, .18);
    report(texts.goldbergGenerateDlc, .18);
    if (app != null) {
      try {
        final ids = GoldbergAppInfoCodec.dlcIds(app).toList();
        final names = <int, String>{};
        var failures = 0;
        var completed = 0;
        if (ids.isNotEmpty) {
          entryProgress(texts.goldbergGenerateDlc, 0, ids.length, .18, .32);
        }
        for (var offset = 0; offset < ids.length; offset += 4) {
          task?.checkCancelled();
          await Future.wait([
            for (final id in ids.skip(offset).take(4))
              () async {
                try {
                  final info = await steam.getAppInfo(id);
                  names[id] = info.name;
                } on TaskCancelled {
                  rethrow;
                } on Exception {
                  failures++;
                } finally {
                  completed++;
                  entryProgress(
                    texts.goldbergGenerateDlc,
                    completed,
                    ids.length,
                    .18,
                    .32,
                  );
                }
              }(),
          ]);
        }
        files.addAll(GoldbergAppInfoCodec.appFiles(app, dlcNames: names));
        parts.add(
          GoldbergInfoPart(
            GoldbergInfoKind.dlc,
            ids.isEmpty
                ? GoldbergInfoStatus.empty
                : failures == 0
                ? GoldbergInfoStatus.complete
                : GoldbergInfoStatus.partial,
            names.length,
            issue: failures == 0
                ? GoldbergInfoIssue.none
                : GoldbergInfoIssue.sourceUnavailable,
          ),
        );
      } on TaskCancelled {
        rethrow;
      } on Exception catch (error) {
        parts.add(_failed(GoldbergInfoKind.dlc, error));
      }
    } else {
      parts.add(
        const GoldbergInfoPart(
          GoldbergInfoKind.dlc,
          GoldbergInfoStatus.unavailable,
          0,
          issue: GoldbergInfoIssue.sourceUnavailable,
        ),
      );
    }

    report(texts.goldbergGenerateDlc, .32);
    if (localContext != null) {
      if (local != null) {
        if (local.interfaces.isNotEmpty) {
          files['steam_interfaces.txt'] = '${local.interfaces.join('\n')}\n';
        }
        try {
          final generated = GoldbergAppInfoCodec.localFiles(
            localContext,
            local,
            app: app,
          );
          _mergeLocalFiles(files, generated);
          final count = generated.length;
          parts.add(
            GoldbergInfoPart(
              GoldbergInfoKind.localConfiguration,
              local.configurationUnavailable
                  ? count == 0
                        ? GoldbergInfoStatus.unavailable
                        : GoldbergInfoStatus.partial
                  : count == 0
                  ? GoldbergInfoStatus.empty
                  : GoldbergInfoStatus.complete,
              count,
              issue: local.configurationUnavailable
                  ? GoldbergInfoIssue.invalidData
                  : GoldbergInfoIssue.none,
            ),
          );
        } on Exception catch (error) {
          parts.add(_failed(GoldbergInfoKind.localConfiguration, error));
        }
        final count = local.interfaces.length;
        parts.add(
          GoldbergInfoPart(
            GoldbergInfoKind.interfaces,
            local.interfacesUnavailable
                ? count == 0
                      ? GoldbergInfoStatus.unavailable
                      : GoldbergInfoStatus.partial
                : count == 0
                ? GoldbergInfoStatus.empty
                : GoldbergInfoStatus.complete,
            count,
            issue: local.interfacesUnavailable
                ? GoldbergInfoIssue.sourceUnavailable
                : GoldbergInfoIssue.none,
          ),
        );
      } else {
        parts.add(_failed(GoldbergInfoKind.localConfiguration, localFailure));
        parts.add(_failed(GoldbergInfoKind.interfaces, localFailure));
      }
    }

    task?.checkCancelled();
    report(texts.goldbergGenerateSchema, .32);
    final resolvedLanguage = local?.language ?? language;
    Map<String, String>? schemaFiles;
    GoldbergInfoIssue schemaIssue = GoldbergInfoIssue.none;
    Object? schemaFailure;
    try {
      final bytes = await steam.getGameStatsSchema(appId);
      schemaFiles = GoldbergSchemaCodec.fromBinarySchema(
        BinaryStatsSchema.decode(bytes),
        appId,
        language: resolvedLanguage,
      );
    } on TaskCancelled {
      rethrow;
    } on Exception catch (error) {
      schemaFailure = error;
      try {
        final cached = settings.steamPath.isEmpty
            ? null
            : await GoldbergSchemaCodec.readCachedSchema(
                settings.steamPath,
                appId,
              );
        if (cached != null) {
          schemaFiles = GoldbergSchemaCodec.fromBinarySchema(
            cached,
            appId,
            language: resolvedLanguage,
          );
          schemaIssue = GoldbergInfoIssue.cached;
        }
      } on Exception {
        // An unusable cache is reported with the unavailable online definition.
      }
    }
    if (schemaFiles != null) {
      files.addAll(schemaFiles);
      for (final entry in {
        GoldbergInfoKind.achievements: 'achievements.json',
        GoldbergInfoKind.statistics: 'stats.json',
      }.entries) {
        final text = schemaFiles[entry.value];
        final count = text == null ? 0 : (jsonDecode(text) as List).length;
        parts.add(
          GoldbergInfoPart(
            entry.key,
            count == 0 ? GoldbergInfoStatus.empty : GoldbergInfoStatus.complete,
            count,
            issue: schemaIssue,
          ),
        );
      }
    } else {
      parts.add(_failed(GoldbergInfoKind.achievements, schemaFailure));
      parts.add(_failed(GoldbergInfoKind.statistics, schemaFailure));
    }

    task?.checkCancelled();
    report(texts.goldbergGenerateInventory, .45);
    try {
      final digest = await steam.getItemDefinitionDigest(appId);
      if (digest == null || digest.isEmpty) {
        parts.add(
          const GoldbergInfoPart(
            GoldbergInfoKind.inventory,
            GoldbergInfoStatus.empty,
            0,
          ),
        );
      } else {
        final uri = Uri.https(
          'api.steampowered.com',
          '/IGameInventory/GetItemDefArchive/v0001/',
          {'appid': '$appId', 'digest': digest},
        );
        final bytes = await _download(
          uri,
          task: task,
          maxBytes: 16 * 1024 * 1024,
          progressStart: .48,
          progressEnd: .58,
        );
        final definitions = jsonDecode(
          utf8.decode(bytes).replaceAll('\u0000', ''),
        );
        final generated = GoldbergSchemaCodec.inventoryFiles(definitions);
        files.addAll(generated);
        final count = generated['items.json'] == null
            ? 0
            : (jsonDecode(generated['items.json']!) as Map).length;
        parts.add(
          GoldbergInfoPart(
            GoldbergInfoKind.inventory,
            count == 0 ? GoldbergInfoStatus.empty : GoldbergInfoStatus.complete,
            count,
          ),
        );
      }
    } on TaskCancelled {
      rethrow;
    } on Exception catch (error) {
      parts.add(_failed(GoldbergInfoKind.inventory, error));
    }

    task?.checkCancelled();
    report(texts.goldbergGenerateControllers, .6);
    if (app != null) {
      try {
        final references = GoldbergAppInfoCodec.controllerReferences(app);
        var failures = 0;
        final controls = <String, String>{};
        for (final (index, id) in references.indexed) {
          task?.checkCancelled();
          entryProgress(
            texts.goldbergGenerateControllers,
            index,
            references.length,
            .6,
            .8,
          );
          try {
            final details = await steam.getPublishedFileDetails(appId, id);
            final uri = _steamUri(details.url);
            final bytes = await _download(
              uri,
              task: task,
              maxBytes: 4 * 1024 * 1024,
              expectedBytes: details.size > 0 ? details.size : null,
              progressStart: .6 + .2 * index / references.length,
              progressEnd: .6 + .2 * (index + 1) / references.length,
            );
            final converted = GoldbergControllerCodec.convert(
              utf8.decode(bytes),
            );
            if (converted.isEmpty) failures++;
            for (final entry in converted.entries) {
              controls.putIfAbsent(entry.key, () => entry.value);
            }
          } on TaskCancelled {
            rethrow;
          } on Exception {
            failures++;
          } finally {
            entryProgress(
              texts.goldbergGenerateControllers,
              index + 1,
              references.length,
              .6,
              .8,
            );
          }
        }
        files.addAll(controls);
        parts.add(
          GoldbergInfoPart(
            GoldbergInfoKind.controllers,
            references.isEmpty
                ? GoldbergInfoStatus.empty
                : controls.isEmpty
                ? GoldbergInfoStatus.unavailable
                : failures == 0
                ? GoldbergInfoStatus.complete
                : GoldbergInfoStatus.partial,
            controls.length,
            issue: failures == 0
                ? GoldbergInfoIssue.none
                : GoldbergInfoIssue.sourceUnavailable,
          ),
        );
      } on Exception catch (error) {
        if (error is TaskCancelled) rethrow;
        parts.add(_failed(GoldbergInfoKind.controllers, error));
      }
    } else {
      parts.add(
        const GoldbergInfoPart(
          GoldbergInfoKind.controllers,
          GoldbergInfoStatus.unavailable,
          0,
          issue: GoldbergInfoIssue.sourceUnavailable,
        ),
      );
    }

    task?.checkCancelled();
    report(texts.goldbergGenerateImages, .8);
    final achievementsText = files['achievements.json'];
    if (achievementsText != null) {
      final achievements = (jsonDecode(achievementsText) as List)
          .map((value) => Map<String, dynamic>.from(value as Map))
          .toList();
      final urls = <String>{
        for (final achievement in achievements)
          for (final key in ['icon', 'icongray'])
            if (achievement[key] is String &&
                (achievement[key] as String).isNotEmpty)
              achievement[key] as String,
      }.toList();
      final paths = <String, String>{};
      var totalBytes = 0;
      var completed = 0;
      if (urls.isNotEmpty) {
        entryProgress(texts.goldbergGenerateImages, 0, urls.length, .8, 1);
      }
      for (var offset = 0; offset < urls.length; offset += 4) {
        task?.checkCancelled();
        await Future.wait([
          for (final url in urls.skip(offset).take(4))
            () async {
              try {
                final bytes = await _download(
                  _steamUri(url),
                  task: task,
                  maxBytes: 4 * 1024 * 1024,
                  progressStart: .8,
                  progressEnd: 1,
                  reportProgress: false,
                );
                if (!NetworkPreferences.isImage(bytes) ||
                    totalBytes + bytes.length > 64 * 1024 * 1024) {
                  return;
                }
                final name = sha256
                    .convert(utf8.encode(url))
                    .toString()
                    .substring(0, 24);
                final extension = bytes[0] == 0xff
                    ? 'jpg'
                    : bytes[0] == 0x47
                    ? 'gif'
                    : bytes[0] == 0x52
                    ? 'webp'
                    : 'png';
                final path = 'achievement_images/$name.$extension';
                totalBytes += bytes.length;
                assets[path] = bytes;
                paths[url] = path;
              } on TaskCancelled {
                rethrow;
              } on Exception {
                // Missing images must not discard the achievement definitions.
              } finally {
                completed++;
                entryProgress(
                  texts.goldbergGenerateImages,
                  completed,
                  urls.length,
                  .8,
                  1,
                );
              }
            }(),
        ]);
      }
      for (final achievement in achievements) {
        for (final key in ['icon', 'icongray']) {
          achievement[key] = paths[achievement[key]] ?? '';
        }
      }
      files['achievements.json'] =
          '${const JsonEncoder.withIndent('  ').convert(achievements)}\n';
      parts.add(
        GoldbergInfoPart(
          GoldbergInfoKind.images,
          urls.isEmpty
              ? GoldbergInfoStatus.empty
              : paths.length == urls.length
              ? GoldbergInfoStatus.complete
              : GoldbergInfoStatus.partial,
          paths.length,
          issue: paths.length == urls.length
              ? GoldbergInfoIssue.none
              : GoldbergInfoIssue.sourceUnavailable,
        ),
      );
    } else {
      parts.add(
        const GoldbergInfoPart(
          GoldbergInfoKind.images,
          GoldbergInfoStatus.empty,
          0,
        ),
      );
    }
    task?.checkCancelled();
    report(texts.goldbergGenerateComplete, 1);
    return GoldbergGameInfoResult(
      files: Map.unmodifiable(files),
      assets: Map.unmodifiable(assets),
      parts: List.unmodifiable(parts),
    );
  }

  Future<Uint8List> _download(
    Uri uri, {
    required int maxBytes,
    int? expectedBytes,
    double progressStart = 0,
    double progressEnd = 1,
    bool reportProgress = true,
    TaskContext? task,
  }) => DownloadManager(_client).bytes(
    uri,
    task: task == null ? null : _DownloadTask(task, reportProgress),
    maxBytes: maxBytes,
    expectedBytes: expectedBytes,
    progressStart: progressStart,
    progressEnd: progressEnd,
    headers: const {'User-Agent': 'FlSteamLua'},
    requestTimeout: const Duration(seconds: 20),
    receiveTimeout: const Duration(seconds: 30),
    validateRedirect: (_, target) {
      if (_steamUri(target.toString()) != target) {
        throw const FormatException('Invalid Steam download redirect');
      }
    },
  );

  static Uri _steamUri(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !{'https', 'http'}.contains(uri.scheme) ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        !(uri.host == 'api.steampowered.com' ||
            uri.host == 'steamcommunity.com' ||
            uri.host == 'steamcdn-a.akamaihd.net' ||
            ['steamstatic.com', 'steamusercontent.com', 'steamcontent.com'].any(
              (domain) => uri.host == domain || uri.host.endsWith('.$domain'),
            ))) {
      throw const FormatException('Invalid Steam download URL');
    }
    final secure = uri.scheme == 'http' ? uri.replace(scheme: 'https') : uri;
    if (secure.port != 443) {
      throw const FormatException('Invalid Steam download port');
    }
    return secure;
  }

  static void _mergeLocalFiles(
    Map<String, String> target,
    Map<String, String> generated,
  ) {
    for (final entry in generated.entries) {
      final current = target[entry.key];
      if (current == null) {
        target[entry.key] = entry.value;
      } else if (entry.key.endsWith('.ini')) {
        target[entry.key] = updatePatchIniEntries(
          current,
          readPatchIniEntries(entry.value),
        );
      } else if (entry.key == 'supported_languages.txt') {
        final languages = {
          ...const LineSplitter().convert(current),
          ...const LineSplitter().convert(entry.value),
        };
        target[entry.key] = '${languages.join('\n')}\n';
      } else {
        target[entry.key] = entry.value;
      }
    }
  }

  static GoldbergInfoPart _failed(GoldbergInfoKind kind, Object? error) =>
      GoldbergInfoPart(
        kind,
        GoldbergInfoStatus.unavailable,
        0,
        issue: error is FormatException
            ? GoldbergInfoIssue.invalidData
            : GoldbergInfoIssue.sourceUnavailable,
      );

  void close() {
    if (_ownsClient) _client.close();
  }
}

/// Keeps cancellation active while the generator owns concurrent item progress.
class _DownloadTask extends TaskContext {
  _DownloadTask(this.parent, this.emitProgress) : super(parent.task, () {});

  final TaskContext parent;
  final bool emitProgress;

  @override
  void reportProgress(String message, [double? progress]) {
    // Unknown content lengths leave the current stage percentage in place.
    if (emitProgress && progress != null) {
      parent.reportProgress(message, progress);
    }
  }
}
