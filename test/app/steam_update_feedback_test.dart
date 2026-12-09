import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/app/app_services.dart';
import 'package:fl_steam_lua/app/settings_page.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/resource_coordinator.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/prism_test_app.dart';

class _Library extends LibraryService {
  _Library(AppPaths paths, SettingsStore settings)
    : super(paths: paths, settings: settings);

  final loaded = Completer<void>();

  @override
  Future<bool> isSteamRunning() async => false;

  @override
  Future<SteamUpdateControlSettings> readSteamUpdateControl() async {
    final value = await super.readSteamUpdateControl();
    if (!loaded.isCompleted) loaded.complete();
    return value;
  }
}

class _Services extends AppServices {
  _Services(super.paths) {
    _fixture = _Library(paths, settings);
  }

  _Library? _fixture;
  _Library get fixture => _fixture!;

  @override
  LibraryService get library => _fixture ?? super.library;

  @override
  void dispose() {
    super.library.dispose();
    super.dispose();
  }
}

void main() {
  testWidgets(
    'Steam update switches respond while the config commit waits and keep unrelated settings usable',
    (tester) async {
      late Directory temporary;
      late _Services services;
      late File config;
      await tester.runAsync(() async {
        temporary = await Directory.systemTemp.createTemp(
          'steam-update-feedback-',
        );
        final steam = await Directory(p.join(temporary.path, 'Steam')).create();
        await File(p.join(steam.path, 'steam.exe')).writeAsString('fixture');
        config = await File(p.join(steam.path, 'Steam.cfg'))
            .writeAsString('OtherSetting=keep\n');
        services = _Services(AppPaths(p.join(temporary.path, 'app')));
        await services.paths.initialize();
        await services.settings.set('steamPath', steam.path);
      });
      await tester.binding.setSurfaceSize(const Size(1100, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final gate = Completer<void>();
      Future<void>? blocker;
      try {
        await tester.runAsync(() async {
          await tester.pumpWidget(
            TestApp(
              locale: const Locale('en'),
              localizationsDelegates: appLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (_, child) => flapp.StatusManager(child: child!),
              home: SteamFilesPage(services: services),
            ),
          );
          await services.fixture.loaded.future.timeout(
            const Duration(seconds: 5),
          );
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        Finder control(String key) => find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(ui.Switch),
        );
        final checks = control('disable-steam-update-check');
        final forced = control('disable-steam-forced-update');
        final originalState = tester.state(checks);
        await tester.runAsync(() async {
          blocker = services.library.operations.run([
            ResourceAccess.write(ResourceScope.file(config.path)),
          ], () => gate.future);
          tester.widget<ui.Switch>(checks).onChanged!(false);
          await Future<void>.delayed(Duration.zero);
        });
        await tester.pump();

        expect(gate.isCompleted, isFalse);
        expect(tester.widget<ui.Switch>(checks).value, isFalse);
        expect(tester.state(checks), same(originalState));
        expect(tester.widget<ui.Switch>(forced).onChanged, isNotNull);
        expect(
          tester
              .widget<flapp.AppScaffold>(find.byType(flapp.AppScaffold))
              .isLoading,
          isFalse,
        );
        expect(
          await tester.runAsync(config.readAsString),
          'OtherSetting=keep\n',
        );

        await tester.runAsync(() async {
          tester.widget<ui.Switch>(forced).onChanged!(false);
          await Future<void>.delayed(Duration.zero);
        });
        await tester.pump();
        expect(tester.widget<ui.Switch>(forced).value, isFalse);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          gate.complete();
          await blocker;
          await services.library.operations.idle;
        });
        final source = (await tester.runAsync(config.readAsString))!;
        expect(source, contains('OtherSetting=keep'));
        expect(source, contains('BootStrapperInhibitAll=enable'));
        expect(source, contains('BootStrapperForceSelfUpdate=disable'));
        expect(tester.takeException(), isNull);
      } finally {
        if (!gate.isCompleted) gate.complete();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await blocker;
          await services.library.operations.idle;
          await services.library.setSteamUpdateControl(
            const SteamUpdateControlSettings(),
          );
          await services.applicationLog.close();
          services.dispose();
          await temporary.delete(recursive: true);
        });
      }
    },
  );
}
