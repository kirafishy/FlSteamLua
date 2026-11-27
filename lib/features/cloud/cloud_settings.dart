part of 'cloud_service.dart';

class CloudPluginSettings {
  const CloudPluginSettings({
    this.parentalBypassPlaytime = false,
    this.parentalIgnorePlaytime = false,
  });

  final bool parentalBypassPlaytime, parentalIgnorePlaytime;

  Map<String, dynamic> toJson() => {
    'parental_bypass_playtime': parentalBypassPlaytime,
    'parental_ignore_playtime': parentalIgnorePlaytime,
    'auto_update_dll': false,
  };

  factory CloudPluginSettings.fromJson(Map<String, dynamic> data) {
    final bypass = data['parental_bypass_playtime'] ?? false;
    final ignore = data['parental_ignore_playtime'] ?? false;
    if (bypass is! bool || ignore is! bool) {
      throw const FormatException('Invalid CloudRedirect family settings');
    }
    return CloudPluginSettings(
      parentalBypassPlaytime: bypass,
      parentalIgnorePlaytime: ignore,
    );
  }
}

extension CloudSettings on CloudService {
  Future<CloudPluginSettings> cloudPluginSettings() async =>
      CloudPluginSettings.fromJson(await _readConfig());

  Future<void> saveCloudPluginSettings(CloudPluginSettings values) async {
    await _writeConfig(values.toJson());
    await refresh(includeRemote: false);
  }

  int _googleDriveUploadBuffer(Map<String, dynamic> values) {
    final buffer = values['upload_inflight_mb'] ?? 24;
    if (buffer is! int || buffer < 24 || buffer > 64) {
      throw FormatException(_l10n.cloudUploadBufferInvalid);
    }
    return buffer;
  }

  Future<Map<String, String>> inspectSaveMetadata(CloudSave save) async {
    const names = [
      'state.cloudredirect',
      'cn.cloudredirect',
      'root_token.cloudredirect',
      'file_tokens.cloudredirect',
    ];
    const maxMetadataBytes = 16 * 1024 * 1024;
    final result = <String, String>{};
    if (save.isRemote) {
      final remote = await remoteFor(save.storageId);
      final files = {
        for (final file in await remote.list(save.path)) file.path: file,
      };
      for (final name in names) {
        final path = p.posix.join(save.path, name);
        final entry = files[path];
        if (entry == null) continue;
        if (entry.isDirectory || entry.size > maxMetadataBytes) {
          throw const FormatException('Invalid CloudRedirect metadata file');
        }
        final bytes = await remote.read(path);
        if (bytes.length > maxMetadataBytes) {
          throw const FormatException('CloudRedirect metadata is too large');
        }
        result[name] = utf8.decode(bytes);
      }
    } else {
      for (final name in names) {
        final file = File(p.join(save.path, name));
        if (!await file.exists()) continue;
        if (await file.length() > maxMetadataBytes) {
          throw const FormatException('CloudRedirect metadata is too large');
        }
        result[name] = await file.readAsString();
      }
    }
    return result;
  }
}
