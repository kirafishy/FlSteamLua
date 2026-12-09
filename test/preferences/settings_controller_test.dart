import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/app/theme_settings_page.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/resource_coordinator.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/preferences/settings_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

class _ControlledSettings extends SettingsStore {
  _ControlledSettings(super.paths);

  Completer<void>? gate;
  String? failNextKey;
  final saves = <String>[];

  @override
  Future<void> set(String key, Object? value) async {
    saves.add(key);
    await gate?.future;
    if (failNextKey == key) {
      failNextKey = null;
      throw const FileSystemException('Settings file is read-only');
    }
    await super.set(key, value);
  }
}

void main() {
  late Directory root;
  late _ControlledSettings settings;
  late SettingsController controller;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('settings-controller-');
    final paths = AppPaths(root.path);
    await paths.initialize();
    settings = _ControlledSettings(paths);
    controller = SettingsController.forStore(settings);
  });

  tearDown(() async {
    await controller.flush();
    SettingsController.disposeForStore(settings);
    settings.dispose();
    await root.delete(recursive: true);
  });

  test('all entry points reuse the same target and confirmed state', () async {
    final otherPage = SettingsController.forStore(settings);
    expect(otherPage, same(controller));
    expect(otherPage.theme, same(controller.theme));
    final gate = Completer<void>();
    settings.gate = gate;
    final theme = controller.theme.set('dark');
    final sidebar = otherPage.sidebarBlur.set(true);

    expect(otherPage.theme.value, 'dark');
    expect(otherPage.sidebarBlur.value, isTrue);
    expect(controller.theme.confirmed, 'system');
    expect(controller.sidebarBlur.confirmed, isFalse);
    expect(settings.theme, 'system');
    expect(settings.sidebarBlur, isFalse);
    expect(controller.theme.phase, OperationPhase.running);
    expect(controller.sidebarBlur.phase, OperationPhase.waiting);
    expect(settings.saves, ['theme']);

    gate.complete();
    await Future.wait([theme, sidebar]);
    expect(settings.theme, 'dark');
    expect(settings.sidebarBlur, isTrue);
    expect(controller.theme.confirmed, 'dark');
    expect(controller.sidebarBlur.isPending, isFalse);
    expect(settings.saves, ['theme', 'sidebarBlur']);
  });

  test('failure keeps a later accepted value and unrelated settings', () async {
    final gate = Completer<void>();
    settings.gate = gate;
    settings.failNextKey = 'theme';
    final failed = expectLater(
      controller.theme.set('dark'),
      throwsA(
        isA<FileSystemException>().having(
          (error) => error.message,
          'message',
          'Settings file is read-only',
        ),
      ),
    );
    final later = controller.theme.set('light');
    final independent = controller.sidebarBlur.set(true);
    expect(controller.theme.value, 'light');
    expect(controller.sidebarBlur.value, isTrue);
    gate.complete();
    await failed;
    await Future.wait<Object?>([later, independent]);
    expect(controller.theme.value, 'light');
    expect(controller.theme.confirmed, 'light');
    expect(controller.sidebarBlur.confirmed, isTrue);
    expect(settings.saves, ['theme', 'theme', 'sidebarBlur']);
  });

  test(
    'externally confirmed settings and decoded color lists update shared state',
    () async {
      await settings.set('themeColors', [0xff123456, 0xff654321]);
      await settings.flush();
      final loaded = SettingsStore(settings.paths);
      await loaded.load();
      final fromDisk = SettingsController.forStore(loaded);
      try {
        expect(fromDisk.themeColors.value, [0xff123456, 0xff654321]);
        final theme = controller.theme;
        await settings.set('theme', 'dark');
        expect(theme.value, 'dark');
        expect(theme.confirmed, 'dark');
        expect(theme.isPending, isFalse);
      } finally {
        SettingsController.disposeForStore(loaded);
        loaded.dispose();
      }
    },
  );

  test(
    'confirmed notifications may initialize another shared setting',
    () async {
      final theme = controller.theme;
      final observed = <bool>[];
      void changed() => observed.add(controller.sidebarBlur.value);
      controller.addListener(changed);
      try {
        await settings.set('theme', 'dark');
        expect(theme.confirmed, 'dark');
        expect(controller.sidebarBlur.confirmed, isFalse);
        expect(observed, [false]);
      } finally {
        controller.removeListener(changed);
      }
    },
  );

  testWidgets(
    'appearance choices use shared targets before persistence finishes',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        TestApp(
          theme: appui.buildAppTheme(),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: ThemeSettingsPage(settings: settings),
        ),
      );
      await tester.pumpAndSettle();
      final gate = Completer<void>();
      settings.gate = gate;
      try {
        await tester.runAsync(() async {
          await tester.tap(find.byKey(const ValueKey('theme-mode-dark')));
        });
        await tester.pump(const Duration(milliseconds: 100));
        expect(controller.theme.value, 'dark');
        expect(controller.theme.confirmed, 'system');
        expect(settings.theme, 'system');
        expect(
          tester
              .widget<flapp.PreviewChoiceGroup<String>>(
                find.byType(flapp.PreviewChoiceGroup<String>).first,
              )
              .value,
          'dark',
        );
      } finally {
        await tester.runAsync(() async {
          if (!gate.isCompleted) gate.complete();
          await controller.flush();
        });
      }
      await tester.pumpAndSettle();
      expect(settings.theme, 'dark');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
