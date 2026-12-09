import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../core/settings_store.dart';
import '../../core/task_center.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import '../content_sources/content_resolver.dart';
import '../content_sources/content_source_registry.dart';
import '../manifests/manifest_models.dart';
import 'manifest_monitor.dart';

class ManifestMonitorDownloads extends ChangeNotifier {
  ManifestMonitorDownloads({
    required this.registry,
    required this.settings,
    required this.cdn,
  }) {
    registry.addListener(notifyListeners);
  }

  final ContentSourceRegistry registry;
  final SettingsStore settings;
  final ManifestCdnDownloader cdn;

  String? get sourceId =>
      settings.get<String?>('manifestMonitorSourceId', null);

  List<ContentSourceDefinition> get sources => registry.sources
      .where(
        (source) =>
            source.enabled &&
            source.capabilities.contains(ContentCapability.manifestFiles),
      )
      .toList(growable: false);

  ContentSourceDefinition? get selectedSource =>
      sources.where((source) => source.id == sourceId).firstOrNull;

  Future<void> selectSource(String? id) async {
    if (id != null && !sources.any((source) => source.id == id)) {
      throw ArgumentError.value(
        id,
        'id',
        localizationsFor(settings.language).manifestMonitorSourceUnavailable,
      );
    }
    if (id == sourceId) return;
    // Registry already relays SettingsStore notifications.
    await settings.set('manifestMonitorSourceId', id);
  }

  Future<File> download(
    String steamPath,
    ManifestRequest request,
    TaskContext task,
  ) async {
    task.checkCancelled();
    final id = sourceId;
    if (id == null) return cdn.download(steamPath, request, task);
    final texts = localizationsFor(settings.language);
    final source = selectedSource;
    if (source == null) {
      throw ManifestSourceException(
        'not_configured',
        texts.manifestMonitorSourceUnavailable,
      );
    }
    if (!source.configurationComplete) {
      throw ManifestSourceException(
        'missing_key',
        texts.sourceNeedsConfiguration(source.name),
      );
    }
    final payload = await registry.fetch(
      id,
      request.appId,
      requestedCapabilities: {ContentCapability.manifestFiles},
      manifestRequest: (
        depotId: request.depotId,
        manifestId: request.manifestId,
      ),
      manifestPins: [
        ManifestPin(
          depotId: request.depotId,
          manifestId: request.manifestId,
          sourceId: id,
        ),
      ],
      task: task,
    );
    final artifact = await ContentResolver(registry).resolveManifestFile(
      payload,
      depotId: request.depotId,
      manifestId: request.manifestId,
      task: task,
    );
    if (artifact == null) {
      throw ManifestSourceException(
        'not_found',
        texts.manifestMonitorTargetMissing(request.depotId, request.manifestId),
      );
    }
    task.checkCancelled();
    final directory = Directory(p.join(steamPath, 'depotcache'));
    await directory.create(recursive: true);
    final output = File(p.join(directory.path, artifact.filename));
    final temporary = File('${output.path}.flsteamlua.tmp');
    try {
      await temporary.writeAsBytes(artifact.bytes, flush: true);
      task.checkCancelled();
      await temporary.rename(output.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
    task.reportProgress(output.path, 1);
    task.setOutputPath(output.path);
    return output;
  }

  @override
  void dispose() {
    registry.removeListener(notifyListeners);
    super.dispose();
  }
}
