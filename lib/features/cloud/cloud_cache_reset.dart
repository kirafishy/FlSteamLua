// Reset scope adapted from CloudRedirect d00e36704873ac580c18b326eadd5a3a35bacfc1,
// ui/Pages/SettingsPage.xaml.cs, ResetData_Click. SPDX-License-Identifier: MIT
// Full permission notice: assets/licenses/CloudRedirect-MIT.txt.
part of 'cloud_service.dart';

class CloudCacheResetPlan {
  CloudCacheResetPlan._(Iterable<String> roots)
    : roots = List.unmodifiable(roots);

  final List<String> roots;
  List<String> get directories => [
    for (final root in roots)
      for (final name in ['storage', 'blobs', 'saves']) p.join(root, name),
  ];
}

extension CloudCacheReset on CloudService {
  List<String> _cacheResetRoots() {
    final roots = <String>[];
    for (final directory in [settings.steamPath, _kernelRoot()]) {
      if (directory.isEmpty) continue;
      if (!p.isAbsolute(directory)) {
        throw FormatException(_l10n.cloudCacheResetPathInvalid);
      }
      final root = p.normalize(p.join(directory, 'cloud_redirect'));
      if (!roots.any((previous) => p.equals(previous, root))) roots.add(root);
    }
    if (roots.isEmpty) {
      throw FormatException(_l10n.cloudCacheResetPathInvalid);
    }
    return roots;
  }

  Future<CloudCacheResetPlan> previewLocalCacheReset() async {
    final plan = CloudCacheResetPlan._(_cacheResetRoots());
    await _validateCacheReset(plan);
    return plan;
  }

  Future<void> _validateCacheReset(CloudCacheResetPlan plan) async {
    final current = _cacheResetRoots();
    if (current.length != plan.roots.length ||
        !Iterable<int>.generate(current.length)
            .every((index) => p.equals(current[index], plan.roots[index]))) {
      throw StateError(_l10n.cloudCacheResetPathChanged);
    }
    final directories = plan.directories;
    for (final directory in directories) {
      if (await pathContainsLink(directory)) {
        throw FileSystemException(_l10n.cloudCacheResetLinkedPath, directory);
      }
    }
    final resolvedDirectories = [
      for (final directory in directories) await _resolveSavePath(directory),
    ];
    await loadProfiles();
    final config = await _readConfig();
    final folders = {
      if ((config['provider'] as String? ?? 'folder') == 'folder')
        config['sync_path'] as String? ?? syncPath,
      for (final profile in _profiles)
        if (profile.provider == 'folder') profile.folder,
    };
    for (final folder in folders) {
      if (!p.isAbsolute(folder)) {
        throw FormatException(_l10n.cloudFolderAbsolute);
      }
      final resolved = await _resolveSavePath(folder);
      if (resolvedDirectories.any(
        (directory) =>
            p.equals(directory, resolved) ||
            p.isWithin(directory, resolved) ||
            p.isWithin(resolved, directory),
      )) {
        throw FileSystemException(_l10n.cloudCacheResetStorageOverlap, folder);
      }
    }
  }

  Future<void> resetLocalCache(
    CloudCacheResetPlan plan, {
    TaskContext? context,
  }) => _coordinate([
    ResourceAccess.read(_profileRoot),
    for (final directory in plan.directories)
      ResourceAccess.write(ResourceScope.file(directory)),
  ], () => _resetLocalCache(plan, context: context));

  Future<void> _resetLocalCache(
    CloudCacheResetPlan plan, {
    TaskContext? context,
  }) async {
    context?.checkCancelled();
    // Filesystem links, profile paths and the installation root can change
    // while the user reviews the confirmation sheet.
    await _validateCacheReset(plan);
    if ((await _processReader()).any(
      (process) =>
          p.basename(process.executablePath).toLowerCase() == 'steam.exe',
    )) {
      throw StateError(_l10n.cloudSteamMustStop);
    }
    final directories = plan.directories;
    for (var index = 0; index < directories.length; index++) {
      context?.checkCancelled();
      final directory = Directory(directories[index]);
      if (await directory.exists()) await directory.delete(recursive: true);
      context?.reportProgress(directory.path, (index + 1) / directories.length);
    }
    final cacheIds = _saves
        .where((save) => save.location == CloudSaveLocation.cache)
        .map((save) => save.id)
        .toSet();
    _saves = _saves
        .where((save) => save.location != CloudSaveLocation.cache)
        .toList();
    fileDetails.removeWhere((id, _) => cacheIds.contains(id));
    locationErrors.removeWhere((id, _) => cacheIds.contains(id));
    syncResults.clear();
    _notify();
  }
}
