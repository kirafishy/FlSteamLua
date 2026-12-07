import 'dart:io';

import 'package:fl_steam_lua/app/app_services.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/steam_client_status.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:fl_steam_lua/features/logs/app_log_service.dart';
import 'package:fl_steam_lua/features/logs/log_service.dart';
import 'package:fl_steam_lua/features/preferences/preferences_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

typedef _VisibilityChange = ({String service, bool foreground});

class _IdleLibrary extends LibraryService {
  _IdleLibrary(AppPaths paths, SettingsStore settings, this.changes)
    : super(
        paths: paths,
        settings: settings,
        processSnapshotReader: () async => const [],
      );

  final List<_VisibilityChange> changes;

  @override
  void setForeground(bool value) {
    changes.add((service: 'library', foreground: value));
    super.setForeground(value);
  }
}

class _IdleSteamStatus extends SteamClientStatus {
  _IdleSteamStatus(SettingsStore settings, LibraryService library, this.changes)
    : super(settings: settings, actions: library.processActions);

  final List<_VisibilityChange> changes;

  @override
  void setForeground(bool value) {
    changes.add((service: 'steam', foreground: value));
    super.setForeground(value);
  }
}

class _IdlePreferences extends PreferencesController {
  _IdlePreferences(
    AppPaths paths,
    SettingsStore settings,
    LibraryService library,
    TaskCenter tasks,
    this.changes,
  ) : super(
        paths: paths,
        settings: settings,
        library: library,
        tasks: tasks,
        supportsStartup: false,
        watchFiles: false,
      );

  final List<_VisibilityChange> changes;

  @override
  void setForeground(bool value) {
    changes.add((service: 'preferences', foreground: value));
    super.setForeground(value);
  }
}

class _IdleLogs extends LogService {
  _IdleLogs(AppLogService application, this.changes)
    : super(
        application: application,
        kernelRoot: () => '',
        steamRoot: () => '',
      );

  final List<_VisibilityChange> changes;

  @override
  void setForeground(bool value) {
    changes.add((service: 'logs', foreground: value));
    super.setForeground(value);
  }
}

class _IdleServices extends AppServices {
  _IdleServices(super.paths) {
    super.library.dispose();
    super.steamStatus.dispose();
    super.preferences.dispose();
    super.logs.dispose();
  }

  final changes = <_VisibilityChange>[];
  bool disposed = false;

  @override
  LibraryService get library => _library;
  late final _library = _IdleLibrary(paths, settings, changes);

  @override
  SteamClientStatus get steamStatus => _steamStatus;
  late final _steamStatus = _IdleSteamStatus(settings, library, changes);

  @override
  PreferencesController get preferences => _preferences;
  late final _preferences = _IdlePreferences(
    paths,
    settings,
    library,
    tasks,
    changes,
  );

  @override
  LogService get logs => _logs;
  late final _logs = _IdleLogs(applicationLog, changes);

  @override
  void dispose() {
    super.dispose();
    disposed = true;
  }
}

void main() {
  late _IdleServices services;

  setUp(() {
    // Construct uninitialized services so the clock tests never scan files,
    // spawn native workers, write settings or start network checks.
    services = _IdleServices(
      AppPaths(
        p.join(
          Directory.current.path,
          '.temp',
          'memory-optimization-20261207',
          'background-polling',
          'idle-fixture',
        ),
      ),
    );
  });

  tearDown(() {
    if (!services.disposed) services.dispose();
  });

  List<_VisibilityChange> expectedChanges(bool foreground) => [
    for (final name in ['library', 'steam', 'preferences', 'logs'])
      (service: name, foreground: foreground),
  ];

  testWidgets('a short hidden interval never suspends or refreshes services', (
    tester,
  ) async {
    services.setForeground(false);
    expect(services.foreground.value, isFalse);
    expect(services.backgroundIdle.value, isFalse);
    await tester.pump(const Duration(milliseconds: 14999));
    expect(services.changes, isEmpty);

    services.setForeground(true);
    expect(services.foreground.value, isTrue);
    await tester.pump(const Duration(seconds: 30));
    expect(services.backgroundIdle.value, isFalse);
    expect(services.changes, isEmpty);
  });

  testWidgets('continuous hiding enters idle once at fifteen seconds', (
    tester,
  ) async {
    final idleChanges = <bool>[];
    services.backgroundIdle.addListener(
      () => idleChanges.add(services.backgroundIdle.value),
    );
    services.setForeground(false);
    await tester.pump(const Duration(seconds: 7));
    services.setForeground(false);
    await tester.pump(const Duration(milliseconds: 7999));
    expect(services.backgroundIdle.value, isFalse);
    expect(services.changes, isEmpty);

    await tester.pump(const Duration(milliseconds: 1));
    expect(services.backgroundIdle.value, isTrue);
    expect(services.changes, expectedChanges(false));
    await tester.pump(const Duration(seconds: 30));
    expect(services.changes, expectedChanges(false));

    services.setForeground(true);
    services.setForeground(true);
    expect(services.backgroundIdle.value, isFalse);
    expect(services.changes, [
      ...expectedChanges(false),
      ...expectedChanges(true),
    ]);
    expect(idleChanges, [true, false]);
  });

  testWidgets('each hidden interval gets a fresh complete grace period', (
    tester,
  ) async {
    services.setForeground(false);
    await tester.pump(const Duration(seconds: 10));
    services.setForeground(true);
    services.setForeground(false);
    await tester.pump(const Duration(seconds: 5));
    expect(services.backgroundIdle.value, isFalse);
    expect(services.changes, isEmpty);

    await tester.pump(const Duration(seconds: 10));
    expect(services.backgroundIdle.value, isTrue);
    expect(services.changes, expectedChanges(false));
  });

  testWidgets('shutdown cancels a pending background transition', (
    tester,
  ) async {
    services.setForeground(false);
    await tester.runAsync(services.shutdown);
    await tester.pump(AppServices.backgroundIdleDelay);
    expect(services.backgroundIdle.value, isFalse);
    expect(services.changes, isEmpty);
  });

  testWidgets('disposal cancels a pending background transition', (
    tester,
  ) async {
    services.setForeground(false);
    services.dispose();
    await tester.pump(AppServices.backgroundIdleDelay);
    expect(services.changes, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
