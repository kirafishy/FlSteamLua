import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../core/app_release.dart';
import '../../core/app_paths.dart';
import '../../core/release_repository.dart';
import '../../core/settings_store.dart';
import '../../core/task_center.dart';
import '../../platform/desktop/startup_registration.dart';
import '../../platform/desktop/update_service.dart';
import '../cloud/cloud_service.dart';
import '../library/kv1.dart';
import '../library/library_service.dart';
import '../library/lua_directories.dart';
import '../kernel/kernel_install_paths.dart';
import '../network/network_preferences.dart';
import '../../ui/localization.dart';

typedef PreferencesTimerFactory =
    Timer Function(Duration interval, void Function(Timer timer) callback);
typedef PreferencesUpdateFactory = UpdateService Function(String repository);

/// App-owned preferences keep background work alive when a settings page closes.
class PreferencesController extends ChangeNotifier {
  PreferencesController({
    required this.paths,
    required this.settings,
    required this.library,
    required this.tasks,
    this.currentVersion = appVersion,
    StartupRegistration? startup,
    PreferencesTimerFactory? periodicTimer,
    PreferencesUpdateFactory? updateFactory,
    Future<void> Function()? libraryRefresh,
    this.kernelUpdateCheck,
    this.cloudPluginUpdateCheck,
    this.cloud,
    this.keyCacheUpdateDue,
    this.watchFiles = true,
    bool? supportsStartup,
  }) : _startup = startup ?? StartupRegistration(),
       _periodic = periodicTimer ?? Timer.periodic,
       _updateFactory =
           updateFactory ??
           ((repo) => UpdateService(
             repository: repo,
             client: NetworkHttpClient(settings: settings),
             closeClient: true,
           )),
       _libraryRefresh = libraryRefresh ?? (() => library.refresh()),
       supportsStartup = supportsStartup ?? Platform.isWindows;

  final AppPaths paths;
  final SettingsStore settings;
  final LibraryService library;
  final TaskCenter tasks;
  final String currentVersion;
  final bool supportsStartup;
  final bool watchFiles;
  final Future<void> Function()? kernelUpdateCheck;
  final Future<CloudPluginRelease?> Function()? cloudPluginUpdateCheck;
  final CloudService? cloud;
  final Future<void> Function()? keyCacheUpdateDue;
  final StartupRegistration _startup;
  final PreferencesTimerFactory _periodic;
  final PreferencesUpdateFactory _updateFactory;
  final Future<void> Function() _libraryRefresh;
  final Set<Future<void>> _background = {};
  final List<StreamSubscription<FileSystemEvent>> _watchers = [];
  Timer? _refreshTimer;
  Timer? _updateTimer;
  Timer? _kernelUpdateTimer;
  Timer? _cloudPluginUpdateTimer;
  Timer? _keyCacheTimer;
  Timer? _fileDebounce;
  Future<void>? _refreshWork;
  Future<void>? _keyCacheWork;
  Future<ApplicationRelease?>? _updateWork;
  Future<void>? _kernelUpdateWork;
  Future<void>? _cloudPluginUpdateWork;
  String? _refreshSignature;
  String? _updateSignature;
  String? _updateRepository;
  String? _kernelUpdateSignature;
  String? _cloudPluginUpdateSignature;
  String? _cloudPluginUpdateRepository;
  bool? _keyCacheEnabled;
  String? _watchSignature;
  int _watchGeneration = 0;
  bool _initialized = false;
  bool _stopping = false;
  bool _disposed = false;

  bool? startupEnabled;
  bool? offlineEnabled;
  ApplicationRelease? updateRelease;
  CloudPluginRelease? cloudPluginUpdateRelease;
  Object? updateError;
  DateTime? updateCheckedAt;
  Object? platformError;
  Object? backgroundError;

  bool get isCheckingUpdate => _updateWork != null;
  bool get initialized => _initialized;
  bool get autoRefresh => settings.get<bool>('autoLibraryRefresh', true);
  bool get autoUpdateCheck => settings.get<bool>('autoCheckUpdates', true);
  bool get autoKernelUpdateCheck =>
      settings.get<bool>('autoCheckKernelUpdate', true);
  bool get autoCloudPluginUpdateCheck =>
      settings.get<bool>('autoCheckCloudPluginUpdate', true);
  bool get autoKeyCacheUpdate =>
      settings.get<bool>('autoUpdateKeyCache', false);
  int get refreshSeconds => settings.get<int>('libraryRefreshSeconds', 30);
  int get appUpdateIntervalSeconds =>
      settings.get<int>('appUpdateIntervalSeconds', 86400);
  int get kernelUpdateIntervalSeconds =>
      settings.get<int>('kernelUpdateIntervalSeconds', 86400);
  int get cloudPluginUpdateIntervalSeconds =>
      settings.get<int>('cloudPluginUpdateIntervalSeconds', 86400);
  String get _cloudPluginRepository => settings.get<String>(
    'cloudPluginRepository',
    cloudPluginDefaultRepository,
  );

  Future<void> initialize({bool runDueChecks = true}) async {
    if (_initialized) return;
    _initialized = true;
    settings.addListener(_settingsChanged);
    library.addListener(_libraryChanged);
    cloud?.pluginRevision.addListener(_cloudPluginChanged);
    _settingsChanged(runDueChecks: runDueChecks);
    await refreshPlatformState();
  }

  Future<void> setAutoRefresh(bool enabled) =>
      settings.set('autoLibraryRefresh', enabled);

  Future<void> setRefreshSeconds(int seconds) {
    if (seconds < 5 || seconds > 3600) {
      throw ArgumentError.value(seconds, 'seconds', 'Use 5 to 3600 seconds');
    }
    return settings.set('libraryRefreshSeconds', seconds);
  }

  Future<void> setAutoUpdateCheck(bool enabled) =>
      settings.set('autoCheckUpdates', enabled);

  Future<void> setAutoKernelUpdateCheck(bool enabled) =>
      settings.set('autoCheckKernelUpdate', enabled);

  Future<void> setAutoCloudPluginUpdateCheck(bool enabled) =>
      settings.set('autoCheckCloudPluginUpdate', enabled);

  Future<void> setAppUpdateIntervalSeconds(int seconds) {
    if (seconds < 3600 || seconds > 30 * 86400) {
      throw ArgumentError.value(seconds, 'seconds', 'Use 1 hour to 30 days');
    }
    return settings.set('appUpdateIntervalSeconds', seconds);
  }

  Future<void> setKernelUpdateIntervalSeconds(int seconds) {
    if (seconds < 3600 || seconds > 30 * 86400) {
      throw ArgumentError.value(seconds, 'seconds', 'Use 1 hour to 30 days');
    }
    return settings.set('kernelUpdateIntervalSeconds', seconds);
  }

  Future<void> setCloudPluginUpdateIntervalSeconds(int seconds) {
    if (seconds < 3600 || seconds > 30 * 86400) {
      throw ArgumentError.value(seconds, 'seconds', 'Use 1 hour to 30 days');
    }
    return settings.set('cloudPluginUpdateIntervalSeconds', seconds);
  }

  Future<void> setAutoKeyCacheUpdate(bool enabled) =>
      settings.set('autoUpdateKeyCache', enabled);

  void _settingsChanged({bool runDueChecks = true}) {
    if (_stopping || _disposed) return;
    final refresh = '$autoRefresh:$refreshSeconds';
    if (_refreshSignature != refresh) {
      _refreshSignature = refresh;
      _refreshTimer?.cancel();
      _refreshTimer = autoRefresh
          ? _periodic(
              Duration(seconds: refreshSeconds.clamp(5, 3600).toInt()),
              (_) {
                _launch(_refreshLibrary);
              },
            )
          : null;
    }
    final repo = settings.releaseRepository;
    final repositoryChanged =
        _updateRepository != null && _updateRepository != repo;
    _updateRepository = repo;
    final update = '$autoUpdateCheck:$appUpdateIntervalSeconds:$repo';
    if (_updateSignature != update) {
      _updateSignature = update;
      _updateTimer?.cancel();
      _updateTimer = null;
      if (!autoUpdateCheck || repositoryChanged) {
        updateRelease = null;
        updateError = null;
        updateCheckedAt = null;
      }
      if (autoUpdateCheck && _configuredRepository(repo)) {
        final interval = Duration(seconds: appUpdateIntervalSeconds);
        if (runDueChecks) {
          _launch(
            repositoryChanged
                ? () async {
                    await checkUpdates();
                  }
                : _checkAppUpdateIfDue,
          );
        }
        _updateTimer = _periodic(interval, (_) {
          _launch(_checkAppUpdateIfDue);
        });
      }
    }
    final kernelUpdate = '$autoKernelUpdateCheck:$kernelUpdateIntervalSeconds';
    if (_kernelUpdateSignature != kernelUpdate) {
      _kernelUpdateSignature = kernelUpdate;
      _kernelUpdateTimer?.cancel();
      _kernelUpdateTimer = null;
      if (autoKernelUpdateCheck && kernelUpdateCheck != null) {
        final interval = Duration(seconds: kernelUpdateIntervalSeconds);
        if (runDueChecks) _launch(_checkKernelUpdateIfDue);
        _kernelUpdateTimer = _periodic(interval, (_) {
          _launch(_checkKernelUpdateIfDue);
        });
      }
    }
    final cloudRepository = _cloudPluginRepository;
    final cloudRepositoryChanged =
        _cloudPluginUpdateRepository != null &&
        _cloudPluginUpdateRepository != cloudRepository;
    _cloudPluginUpdateRepository = cloudRepository;
    final cloudPluginUpdate =
        '$autoCloudPluginUpdateCheck:$cloudPluginUpdateIntervalSeconds:$cloudRepository';
    if (_cloudPluginUpdateSignature != cloudPluginUpdate) {
      _cloudPluginUpdateSignature = cloudPluginUpdate;
      _cloudPluginUpdateTimer?.cancel();
      _cloudPluginUpdateTimer = null;
      if (!autoCloudPluginUpdateCheck || cloudRepositoryChanged) {
        cloudPluginUpdateRelease = null;
      }
      if (autoCloudPluginUpdateCheck && cloudPluginUpdateCheck != null) {
        final interval = Duration(seconds: cloudPluginUpdateIntervalSeconds);
        if (runDueChecks) {
          _launch(
            () => _checkCloudPluginUpdateIfDue(force: cloudRepositoryChanged),
          );
        }
        _cloudPluginUpdateTimer = _periodic(interval, (_) {
          _launch(_checkCloudPluginUpdateIfDue);
        });
      }
    }
    if (_keyCacheEnabled != autoKeyCacheUpdate) {
      _keyCacheEnabled = autoKeyCacheUpdate;
      _keyCacheTimer?.cancel();
      _keyCacheTimer = null;
      if (autoKeyCacheUpdate && keyCacheUpdateDue != null) {
        if (runDueChecks) _launch(_updateKeyCache);
        _keyCacheTimer = _periodic(const Duration(hours: 1), (_) {
          _launch(_updateKeyCache);
        });
      }
    }
    _configureWatchers();
    _emit();
  }

  static bool _configuredRepository(String repository) =>
      ReleaseRepository.tryParse(repository) != null;

  void _libraryChanged() {
    if (!_stopping && !_disposed) _configureWatchers();
  }

  void _configureWatchers() {
    if (!watchFiles) return;
    final targets = <String, bool>{};
    if (autoRefresh) {
      final root = settings.steamPath.isNotEmpty
          ? settings.steamPath
          : library.steamPath;
      if (root != null && root.isNotEmpty) {
        targets[p.join(root, 'config')] = false;
        targets[p.join(root, 'steamapps')] = false;
        for (final path in LuaDirectories(
          root,
          configRoot: kernelInstallRootOf(settings),
        ).loadOrder) {
          targets[path] = true;
        }
        targets[root] = false;
      }
      for (final game in library.games) {
        if (game.libraryPath != null) {
          targets[p.join(game.libraryPath!, 'steamapps')] = false;
        }
        if (game.luaPath != null) targets[p.dirname(game.luaPath!)] = true;
      }
    }
    final signature = targets.entries
        .map((e) => '${e.key}:${e.value}')
        .join('|');
    if (signature == _watchSignature) return;
    _watchSignature = signature;
    final generation = ++_watchGeneration;
    _launch(() => _replaceWatchers(targets, generation));
  }

  Future<void> _replaceWatchers(
    Map<String, bool> targets,
    int generation,
  ) async {
    final old = List.of(_watchers);
    _watchers.clear();
    for (final watcher in old) {
      await watcher.cancel();
    }
    for (final target in targets.entries) {
      if (_stopping || _disposed || generation != _watchGeneration) return;
      final directory = Directory(target.key);
      if (!await directory.exists()) continue;
      if (_stopping || _disposed || generation != _watchGeneration) return;
      _watchers.add(
        directory
            .watch(recursive: target.value)
            .listen(
              _fileChanged,
              onError: (Object error) {
                backgroundError = error;
                _emit();
              },
            ),
      );
    }
  }

  void _fileChanged(FileSystemEvent event) {
    if (_stopping || !autoRefresh) return;
    final name = p.basename(event.path).toLowerCase();
    if (!name.endsWith('.lua') &&
        !RegExp(r'^appmanifest_\d+\.acf$').hasMatch(name) &&
        name != 'libraryfolders.vdf' &&
        !name.endsWith('.toml')) {
      return;
    }
    _fileDebounce?.cancel();
    _fileDebounce = Timer(const Duration(milliseconds: 500), () {
      _launch(_refreshLibrary);
    });
  }

  Future<void> _refreshLibrary() {
    if (_stopping || !autoRefresh || library.isScanning) return Future.value();
    return _refreshWork ??= _libraryRefresh().whenComplete(() {
      _refreshWork = null;
      // Retry missing directories when a library or Lua folder is created later.
      _watchSignature = null;
      if (!_stopping && !_disposed) _configureWatchers();
    });
  }

  Future<void> _updateKeyCache() {
    if (_stopping || !autoKeyCacheUpdate || keyCacheUpdateDue == null) {
      return Future.value();
    }
    return _keyCacheWork ??= keyCacheUpdateDue!().whenComplete(() {
      _keyCacheWork = null;
    });
  }

  Future<File> downloadApplicationUpdate(ApplicationRelease release) async {
    final service = _updateFactory(settings.releaseRepository);
    try {
      return await tasks.run(
        localizationsFor(settings.language).downloadApplicationUpdate,
        (task) => service.downloadRelease(
          release,
          paths.directory('downloads/updates'),
          task: task,
        ),
      );
    } finally {
      service.dispose();
    }
  }

  Future<ApplicationRelease?> checkUpdates() {
    if (_stopping) return Future.value();
    if (_updateWork != null) return _updateWork!;
    final repository = settings.releaseRepository;
    if (!_configuredRepository(repository)) {
      return Future.error(
        StateError(
          localizationsFor(
            settings.language,
          ).configureTheReleaseRepositoryForThisFlutterApplicationFirst,
        ),
      );
    }
    updateError = null;
    _updateWork = _checkUpdates(repository).whenComplete(() {
      _updateWork = null;
      _emit();
      final currentRepository = settings.releaseRepository;
      if (!_stopping &&
          autoUpdateCheck &&
          currentRepository != repository &&
          _configuredRepository(currentRepository)) {
        _launch(() async {
          await checkUpdates();
        });
      }
    });
    _emit();
    return _updateWork!;
  }

  Future<void> _checkAppUpdateIfDue() async {
    if (_stopping ||
        !autoUpdateCheck ||
        !_configuredRepository(settings.releaseRepository) ||
        !_checkDue(
          'appUpdateLastCheckAt',
          Duration(seconds: appUpdateIntervalSeconds),
        )) {
      return;
    }
    await checkUpdates();
  }

  Future<void> _checkKernelUpdateIfDue() {
    if (_stopping ||
        !autoKernelUpdateCheck ||
        kernelUpdateCheck == null ||
        !_checkDue(
          'kernelUpdateLastCheckAt',
          Duration(seconds: kernelUpdateIntervalSeconds),
        )) {
      return Future.value();
    }
    return _kernelUpdateWork ??= _runKernelUpdateCheck().whenComplete(() {
      _kernelUpdateWork = null;
    });
  }

  Future<void> _runKernelUpdateCheck() async {
    try {
      await kernelUpdateCheck!();
    } finally {
      await settings.set(
        'kernelUpdateLastCheckAt',
        DateTime.now().toUtc().toIso8601String(),
      );
    }
  }

  Future<void> _checkCloudPluginUpdateIfDue({bool force = false}) {
    if (_stopping ||
        !autoCloudPluginUpdateCheck ||
        cloudPluginUpdateCheck == null ||
        (!force &&
            !_checkDue(
              'cloudPluginUpdateLastCheckAt',
              Duration(seconds: cloudPluginUpdateIntervalSeconds),
            ))) {
      return Future.value();
    }
    final repository = _cloudPluginRepository;
    return _cloudPluginUpdateWork ??= _runCloudPluginUpdateCheck(repository)
        .whenComplete(() {
          _cloudPluginUpdateWork = null;
          if (!_stopping &&
              autoCloudPluginUpdateCheck &&
              _cloudPluginRepository != repository) {
            _launch(() => _checkCloudPluginUpdateIfDue(force: true));
          }
        });
  }

  Future<void> _runCloudPluginUpdateCheck(String repository) async {
    try {
      final release = await cloudPluginUpdateCheck!();
      await _updateCloudPluginCandidate(release, repository);
    } finally {
      if (_cloudPluginRepository == repository) {
        await settings.set(
          'cloudPluginUpdateLastCheckAt',
          DateTime.now().toUtc().toIso8601String(),
        );
      }
    }
  }

  Future<void> _updateCloudPluginCandidate(
    CloudPluginRelease? release,
    String repository, {
    bool onlyIfUnchanged = false,
  }) async {
    final previous = cloudPluginUpdateRelease;
    final service = cloud;
    while (!_stopping &&
        autoCloudPluginUpdateCheck &&
        _cloudPluginRepository == repository) {
      final revision = service?.pluginRevision.value;
      final available =
          release != null &&
          (service == null || await service.pluginUpdateAvailable(release));
      if (_stopping ||
          !autoCloudPluginUpdateCheck ||
          _cloudPluginRepository != repository) {
        return;
      }
      // Installation may finish while the local version is being inspected.
      if (revision != service?.pluginRevision.value) continue;
      if (onlyIfUnchanged && !identical(cloudPluginUpdateRelease, previous)) {
        return;
      }
      final candidate = available ? release : null;
      if (!identical(candidate, cloudPluginUpdateRelease)) {
        cloudPluginUpdateRelease = candidate;
        _emit();
      }
      return;
    }
  }

  void _cloudPluginChanged() {
    var release = cloudPluginUpdateRelease;
    final latest = cloud?.latestPluginRelease;
    if (latest != null &&
        (release == null || compareVersions(latest.tag, release.tag) > 0)) {
      release = latest;
    }
    if (!autoCloudPluginUpdateCheck || release == null) return;
    final candidate = release;
    _launch(
      () => _updateCloudPluginCandidate(
        candidate,
        candidate.repository.value,
        onlyIfUnchanged: true,
      ),
    );
  }

  Future<ApplicationRelease?> _checkUpdates(String repository) async {
    final service = _updateFactory(repository);
    try {
      final release = await tasks.run(
        localizationsFor(settings.language).checkApplicationUpdates,
        (_) => service.checkLatest(currentVersion),
      );
      if (settings.releaseRepository == repository) {
        updateRelease = release;
        updateCheckedAt = DateTime.now();
        updateError = null;
      }
      return release;
    } catch (error) {
      if (settings.releaseRepository == repository) {
        updateError = error;
      }
      rethrow;
    } finally {
      try {
        if (settings.releaseRepository == repository) {
          await settings.set(
            'appUpdateLastCheckAt',
            DateTime.now().toUtc().toIso8601String(),
          );
        }
      } finally {
        service.dispose();
      }
    }
  }

  bool _checkDue(String key, Duration interval) {
    final value = settings.get<String>(key, '');
    final checkedAt = DateTime.tryParse(value)?.toUtc();
    if (checkedAt == null) return true;
    final elapsed = DateTime.now().toUtc().difference(checkedAt);
    return elapsed.isNegative || elapsed >= interval;
  }

  Future<void> refreshPlatformState() async {
    platformError = null;
    final errors = <String>[];
    if (supportsStartup) {
      try {
        startupEnabled = await _startup.isEnabled();
      } catch (error) {
        startupEnabled = null;
        errors.add('$error');
      }
    }
    final root = settings.steamPath.isNotEmpty
        ? settings.steamPath
        : library.steamPath;
    if (root != null && root.isNotEmpty) {
      try {
        final file = File(p.join(root, 'config', 'loginusers.vdf'));
        if (await file.exists()) {
          final values = Kv1.parse(await file.readAsString());
          final users = _value(values, 'users');
          final recent = users is Map
              ? users.values
                    .whereType<Map<Object?, Object?>>()
                    .where((user) => _value(user, 'MostRecent') == '1')
                    .firstOrNull
              : null;
          offlineEnabled = recent == null
              ? null
              : _value(recent, 'WantsOfflineMode') == '1';
        } else {
          offlineEnabled = null;
        }
      } catch (error) {
        offlineEnabled = null;
        errors.add('$error');
      }
    } else {
      offlineEnabled = null;
    }
    platformError = errors.isEmpty ? null : errors.join('\n');
    _emit();
  }

  static dynamic _value(Map<Object?, Object?> map, String key) => map.entries
      .where((entry) => entry.key.toString().toLowerCase() == key.toLowerCase())
      .firstOrNull
      ?.value;

  Future<void> setStartupEnabled(bool enabled) async {
    if (!supportsStartup) throw UnsupportedError('Startup requires Windows');
    await tasks.run(
      localizationsFor(settings.language).setStartupRegistration,
      (_) async {
        await _startup.setEnabled(enabled);
        startupEnabled = await _startup.isEnabled();
        _emit();
      },
    );
  }

  Future<void> setOfflineMode(bool enabled) async {
    await tasks.run(localizationsFor(settings.language).setSteamOfflineMode, (
      _,
    ) async {
      await library.setOfflineMode(enabled);
      offlineEnabled = enabled;
      _emit();
    });
  }

  void _launch(Future<void> Function() action) {
    if (_stopping || _disposed) return;
    late final Future<void> work;
    work = Future<void>.sync(action)
        .catchError((Object error) {
          backgroundError = error;
          _emit();
        })
        .whenComplete(() {
          _background.remove(work);
        });
    _background.add(work);
  }

  void _stop() {
    if (_stopping) return;
    _stopping = true;
    if (_initialized) {
      settings.removeListener(_settingsChanged);
      library.removeListener(_libraryChanged);
      cloud?.pluginRevision.removeListener(_cloudPluginChanged);
    }
    _refreshTimer?.cancel();
    _updateTimer?.cancel();
    _kernelUpdateTimer?.cancel();
    _cloudPluginUpdateTimer?.cancel();
    _keyCacheTimer?.cancel();
    _fileDebounce?.cancel();
    _watchGeneration++;
  }

  Future<void> shutdown() async {
    _stop();
    final watchers = List.of(_watchers);
    _watchers.clear();
    for (final watcher in watchers) {
      await watcher.cancel();
    }
    await Future.wait(List.of(_background));
    try {
      await _updateWork;
    } catch (_) {
      /* State and task retain errors. */
    }
    try {
      await _kernelUpdateWork;
    } catch (_) {
      /* Kernel service retains the update state and error. */
    }
    try {
      await _cloudPluginUpdateWork;
    } catch (_) {
      /* Background state and task retain errors. */
    }
    try {
      await _refreshWork;
    } catch (_) {
      /* Background state retains errors. */
    }
    try {
      await _keyCacheWork;
    } catch (_) {
      /* Background state retains errors. */
    }
  }

  Future<void> pauseForStorageMove() => shutdown();

  Future<void> resumeAfterStorageMove() async {
    _stopping = false;
    _initialized = false;
    _refreshSignature = null;
    _updateSignature = null;
    _kernelUpdateSignature = null;
    _cloudPluginUpdateSignature = null;
    _keyCacheEnabled = null;
    _watchSignature = null;
    await initialize(runDueChecks: false);
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _stop();
    _disposed = true;
    for (final watcher in _watchers) {
      unawaited(watcher.cancel());
    }
    _watchers.clear();
    super.dispose();
  }
}
