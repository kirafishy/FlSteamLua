import 'dart:io';

import 'package:fl_steam_lua/app/app_services.dart';
import 'package:fl_steam_lua/app/app_shell.dart';
import 'package:fl_steam_lua/app/quick_start_page.dart';
import 'package:fl_steam_lua/app/settings_page.dart';
import 'package:fl_steam_lua/app/theme_settings_page.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/cloud/cloud_redirect_plugin_page.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/cloud/cloud_storage_page.dart';
import 'package:fl_steam_lua/features/kernel/kernel_settings_page.dart';
import 'package:fl_steam_lua/features/library/lua_directories.dart';
import 'package:fl_steam_lua/features/library/lua_directories_page.dart';
import 'package:fl_steam_lua/main.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  late AppServices services;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('quick-start-');
    services = AppServices(AppPaths(p.join(temp.path, 'app')));
    await services.paths.initialize();
    await services.settings.set('autoCheckKernelUpdate', false);
    await services.settings.set('autoCheckUpdates', false);
    await services.settings.set('themeFollowSystem', false);
  });

  tearDown(() async {
    await services.shutdown();
    services.dispose();
    await temp.delete(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var frame = 0; frame < 4; frame++) {
      await tester.pump(const Duration(milliseconds: 200));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
    }
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> mount(
    WidgetTester tester, {
    double width = 1200,
    bool settleAfterMount = true,
    bool disableAnimations = false,
  }) async {
    tester.view.physicalSize = Size(width, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    if (disableAnimations) {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
    }
    await tester.runAsync(() async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appServicesProvider.overrideWithValue(services)],
          child: const FlSteamLuaApp(),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    if (settleAfterMount) await settle(tester);
  }

  Future<void> revealRow(WidgetTester tester, String id) async {
    final row = find.byKey(ValueKey('quick-start-$id'));
    await tester.ensureVisible(row);
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> advanceStep(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('quick-start-next')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 16));
  }

  testWidgets(
    'first launch opens setup and skipping persists across a new app instance',
    (tester) async {
      await mount(tester);
      expect(find.byType(QuickStartWindow), findsOneWidget);
      expect(find.byType(AppShell), findsNothing);
      expect(find.byType(ui.WindowHeader), findsOneWidget);
      expect(find.byKey(const ValueKey('quick-start-step-0')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('quick-start-cloud-plugin')),
        findsNothing,
      );
      await advanceStep(tester);
      await advanceStep(tester);
      await revealRow(tester, 'cloud-plugin');
      expect(
        find.byKey(const ValueKey('quick-start-cloud-plugin')),
        findsOneWidget,
      );
      await revealRow(tester, 'cloud-storage');
      expect(
        find.byKey(const ValueKey('quick-start-cloud-storage')),
        findsOneWidget,
      );
      expect(services.cloud.storageProfiles, isNotEmpty);
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('quick-start-skip')));
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      await settle(tester);
      expect(services.settings.quickStartDismissed, isTrue);
      expect(find.byType(AppShell), findsOneWidget);
      expect(find.byType(QuickStartPage), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      late AppServices reloaded;
      await tester.runAsync(() async {
        reloaded = AppServices(services.paths);
        await reloaded.settings.load();
      });
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [appServicesProvider.overrideWithValue(reloaded)],
            child: const FlSteamLuaApp(),
          ),
        );
        await settle(tester);
        expect(find.byType(AppShell), findsOneWidget);
        expect(find.byType(QuickStartWindow), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      } finally {
        await tester.runAsync(reloaded.shutdown);
        reloaded.dispose();
      }
    },
  );

  testWidgets('entry animation reveals the guide and respects reduced motion', (
    tester,
  ) async {
    await tester.runAsync(() => services.settings.set('theme', 'light'));
    await mount(tester, settleAfterMount: false);
    expect(
      find.byKey(const ValueKey('quick-start-entry-animation')),
      findsOneWidget,
    );
    final pageContext = tester.element(find.byType(QuickStartPage));
    final lightSurface = Theme.of(
      pageContext,
    ).colorScheme.surfaceContainerLowest;
    final background = tester.widget<DecoratedBox>(
      find.byKey(const ValueKey('quick-start-entry-background')),
    );
    expect(
      (background.decoration as BoxDecoration).gradient!.colors.first,
      lightSurface,
    );
    await tester.pump(const Duration(milliseconds: 800));
    expect(
      find.byKey(const ValueKey('quick-start-entry-animation')),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox.shrink());

    await tester.runAsync(() => services.settings.set('theme', 'dark'));
    await mount(tester, disableAnimations: true);
    expect(
      find.byKey(const ValueKey('quick-start-entry-animation')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('quick-start-next')).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'language and appearance changes apply without leaving the guide',
    (tester) async {
      await mount(tester);
      await tester.runAsync(() async {
        await tester.tap(find.text('English'));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await settle(tester);
      expect(services.settings.language, 'en');
      expect(find.text('Make it yours'), findsOneWidget);
      expect(find.byType(QuickStartPage), findsOneWidget);

      await tester.runAsync(() async {
        tester
            .widgetList<ui.SegmentedControl<String>>(
              find.byKey(const ValueKey('quick-start-theme-mode')),
            )
            .last
            .onChanged('dark');
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      await settle(tester);
      expect(
        Theme.of(tester.element(find.byType(QuickStartPage))).brightness,
        Brightness.dark,
      );
      await tester.runAsync(() async {
        tester
            .widgetList<ThemeColorSwatches>(
              find.byKey(const ValueKey('quick-start-colors')),
            )
            .last
            .onSelect(0xff34c759);
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      await settle(tester);
      expect(services.settings.themeSeed, 0xff34c759);
      expect(services.settings.themeFollowSystem, isFalse);
      await tester.runAsync(() async {
        tester
            .widgetList<ui.SegmentedControl<bool>>(
              find.byKey(const ValueKey('quick-start-sidebar-style')),
            )
            .last
            .onChanged(true);
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      await settle(tester);
      expect(services.settings.sidebarFloating, isTrue);
      expect(services.settings.quickStartDismissed, isFalse);

      expect(
        tester
            .widgetList<ui.SegmentedControl<String>>(
              find.byKey(const ValueKey('quick-start-theme-mode')),
            )
            .last
            .value,
        'dark',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('wizard keeps toolbar navigation fixed while each step scrolls', (
    tester,
  ) async {
    await mount(tester, width: 600);
    tester.view.physicalSize = const Size(600, 560);
    await tester.pump();
    final next = find.byKey(const ValueKey('quick-start-next'));
    final before = tester.getRect(next);
    await advanceStep(tester);
    expect(find.byKey(const ValueKey('quick-start-steam')), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-start-lua')), findsOneWidget);
    await tester.drag(
      find.byType(SingleChildScrollView).last,
      const Offset(0, -400),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getRect(next), before);
    await advanceStep(tester);
    expect(find.byKey(const ValueKey('quick-start-network')), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-start-finish')), findsOneWidget);
    await tester.drag(
      find.byType(SingleChildScrollView).last,
      const Offset(0, -400),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      tester.getRect(find.byKey(const ValueKey('quick-start-finish'))),
      before,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'configuration destinations use existing services and return to the overview',
    (tester) async {
      final steam = Directory(p.join(temp.path, 'steam'));
      await tester.runAsync(() async {
        await steam.create();
        await File(p.join(steam.path, 'steam.exe')).writeAsString('fixture');
        await services.settings.set('steamPath', steam.path);
      });
      await mount(tester);
      await advanceStep(tester);
      expect(find.text(LuaDirectories(steam.path).coreDefault), findsOneWidget);
      await revealRow(tester, 'steam');
      await tester.tap(find.byKey(const ValueKey('quick-start-steam')));
      await settle(tester);
      expect(find.byType(SteamFilesPage), findsOneWidget);
      expect(find.byType(ui.WindowHeader), findsOneWidget);
      Navigator.of(tester.element(find.byType(SteamFilesPage))).pop();
      await settle(tester);
      expect(find.byType(QuickStartPage), findsOneWidget);
      await revealRow(tester, 'lua');
      await tester.tap(find.byKey(const ValueKey('quick-start-lua')));
      await settle(tester);
      expect(
        tester
            .widget<LuaDirectoriesPage>(find.byType(LuaDirectoriesPage))
            .steamPath,
        steam.path,
      );
      expect(
        tester
            .widget<LuaDirectoriesPage>(find.byType(LuaDirectoriesPage))
            .configRoot,
        services.kernel.installRoot,
      );
      Navigator.of(tester.element(find.byType(LuaDirectoriesPage))).pop();
      await settle(tester);
      await advanceStep(tester);
      await revealRow(tester, 'kernel');
      await tester.tap(find.byKey(const ValueKey('quick-start-kernel')));
      await settle(tester);
      expect(
        tester
            .widget<KernelSettingsPage>(find.byType(KernelSettingsPage))
            .service,
        same(services.kernel),
      );
      Navigator.of(tester.element(find.byType(KernelSettingsPage))).pop();
      await settle(tester);
      expect(
        find.byKey(const ValueKey('quick-start-cloud-plugin')),
        findsOneWidget,
      );
      await revealRow(tester, 'cloud-plugin');
      await tester.tap(find.byKey(const ValueKey('quick-start-cloud-plugin')));
      await settle(tester);
      expect(find.byType(CloudRedirectPluginPage), findsOneWidget);
      Navigator.of(tester.element(find.byType(CloudRedirectPluginPage))).pop();
      await settle(tester);
      await revealRow(tester, 'cloud-storage');
      await tester.tap(find.byKey(const ValueKey('quick-start-cloud-storage')));
      await settle(tester);
      expect(find.byType(CloudStoragePage), findsOneWidget);
      Navigator.of(tester.element(find.byType(CloudStoragePage))).pop();
      await settle(tester);
      expect(services.settings.quickStartDismissed, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('settings reopens quick start and closes back to settings', (
    tester,
  ) async {
    await tester.runAsync(
      () => services.settings.set('quickStartDismissed', true),
    );
    await mount(tester);
    final settings = find
        .descendant(
          of: find.byType(ui.NavigationSidebar),
          matching: find.byTooltip('设置'),
        )
        .hitTestable();
    expect(settings, findsOneWidget);
    await tester.tap(settings);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('quick-start-settings')));
    await settle(tester);
    expect(find.byType(QuickStartPage), findsOneWidget);
    expect(find.byType(QuickStartWindow), findsNothing);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('quick-start-skip')));
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });
    await settle(tester);
    expect(find.byType(QuickStartPage), findsNothing);
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(services.settings.quickStartDismissed, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'minimum window with larger text keeps navigation and language reachable',
    (tester) async {
      await tester.runAsync(() async {
        await services.settings.set('textScaleEnabled', true);
        await services.settings.set('textScale', 1.5);
      });
      await mount(tester, width: 760);
      tester.view.physicalSize = const Size(760, 560);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pump();
      await tester.ensureVisible(find.text('English'));
      await tester.pump();
      expect(find.text('English').hitTestable(), findsOneWidget);
      expect(
        find.byKey(const ValueKey('quick-start-next')).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('quick-start-skip')).hitTestable(),
        findsOneWidget,
      );
      await tester.drag(
        find.byType(SingleChildScrollView).last,
        const Offset(0, -500),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.byKey(const ValueKey('quick-start-next')).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test('incomplete setup is offered again after restart', () async {
    await services.settings.set('theme', 'dark');
    final reloaded = SettingsStore(services.paths);
    await reloaded.load();
    expect(reloaded.quickStartDismissed, isFalse);
    expect(reloaded.theme, 'dark');
    reloaded.dispose();
  });
}
