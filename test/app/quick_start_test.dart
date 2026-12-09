import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/window_header.dart' as appui;

import 'dart:io';

import 'package:fl_steam_lua/app/app_services.dart';
import 'package:fl_steam_lua/app/app_shell.dart';
import 'package:fl_steam_lua/app/kernel_installation_page.dart';
import 'package:fl_steam_lua/app/kernel_setup_sheet.dart';
import 'package:fl_steam_lua/app/quick_start_page.dart';
import 'package:fl_steam_lua/app/settings_page.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/content_sources/content_sources_page.dart';
import 'package:fl_steam_lua/features/kernel/kernel_setup_panel.dart';
import 'package:fl_steam_lua/features/kernel/kernel_setup_service.dart';
import 'package:fl_steam_lua/features/kernel/kernel_settings_page.dart';
import 'package:fl_steam_lua/features/library/lua_directories.dart';
import 'package:fl_steam_lua/features/library/lua_directories_page.dart';
import 'package:fl_steam_lua/features/network/network_settings_page.dart';
import 'package:fl_steam_lua/main.dart';
import 'package:flapp_ui/toolbar_search.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _QuickStartServices extends AppServices {
  _QuickStartServices(super.paths) {
    super.cloud.dispose();
  }

  late final CloudService _cloudFixture = CloudService(
    paths: paths,
    settings: settings,
    configDirectory: paths.file('cloud-fixture'),
    kernelRoot: () => kernel.installRoot,
    processReader: () async => [],
  );

  // AppServices passes this getter to KernelSetupService during construction.
  @override
  CloudService get cloud => _cloudFixture;
}

void main() {
  late Directory temp;
  late AppServices services;
  var servicesShutdown = false;

  setUp(() async {
    servicesShutdown = false;
    final testRoot = Directory(
      p.join(Directory.current.path, '.temp', 'tests'),
    );
    await testRoot.create(recursive: true);
    temp = await testRoot.createTemp('quick-start-');
    services = _QuickStartServices(AppPaths(p.join(temp.path, 'app')));
    await services.paths.initialize();
    await services.settings.set('autoCheckKernelUpdate', false);
    await services.settings.set('autoCheckUpdates', false);
    await services.settings.set('themeFollowSystem', false);
  });

  tearDown(() async {
    if (!servicesShutdown) await services.shutdown();
    services.dispose();
    await temp.delete(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var frame = 0; frame < 4; frame++) {
      await tester.pump(const Duration(milliseconds: 200));
      await tester.runAsync(services.settings.flush);
    }
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> shutdownWithPumps(
    WidgetTester tester,
    AppServices target,
  ) async {
    var closed = false;
    final pending = target.shutdown().then((_) => closed = true);
    // Widget-started work belongs to the fake async zone, while filesystem
    // completion and native watchers need the real event loop to advance.
    for (var frame = 0; frame < 200 && !closed; frame++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(closed, isTrue, reason: 'Application shutdown must finish');
    await pending;
    if (identical(target, services)) servicesShutdown = true;
  }

  Future<void> mount(
    WidgetTester tester, {
    double width = 1200,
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
    await settle(tester);
  }

  Future<void> revealRow(WidgetTester tester, String id) async {
    final row = find.byKey(ValueKey('quick-start-$id'));
    await tester.ensureVisible(row);
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> advanceStep(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('quick-start-next')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 16));
  }

  List<double> illustrationProgress(WidgetTester tester, int step) {
    const pieces = [
      ['screen', 'language', 'palette'],
      ['cloud', 'arrow', 'library', 'connection'],
      ['module-0', 'module-1', 'module-2', 'module-3'],
      ['link', 'collection', 'code'],
    ];
    return [
      for (final piece in pieces[step])
        switch (tester.widget(
          find.byKey(ValueKey('quick-start-art-$step-$piece')),
        )) {
          ui.FadeScaleEnterTransition(:final animation) => animation.value,
          ui.FadeSlideEnterTransition(:final animation) => animation.value,
          _ => throw StateError(
            'Illustration piece must use a shared entrance',
          ),
        },
    ];
  }

  testWidgets(
    'first launch opens setup and skipping persists across a new app instance',
    (tester) async {
      await mount(tester);
      expect(find.byType(QuickStartWindow), findsOneWidget);
      expect(find.byType(AppShell), findsNothing);
      expect(find.byType(appui.WindowHeader), findsOneWidget);
      expect(find.byKey(const ValueKey('quick-start-step-0')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('quick-start-language')),
        findsOneWidget,
      );
      expect(find.byType(ui.SegmentedControl<int>), findsNothing);
      final illustration = find.byKey(
        const ValueKey('quick-start-illustration-0'),
      );
      expect(illustration, findsOneWidget);
      final brand = find.descendant(
        of: find.byType(ToolbarSearchBar),
        matching: find.byWidgetPredicate((widget) {
          if (widget is! Image) return false;
          final asset = widget.image;
          return asset is AssetImage &&
              asset.assetName.startsWith('assets/branding/app');
        }),
      );
      expect(brand, findsOneWidget);
      expect(
        tester
            .getRect(find.byType(QuickStartPage))
            .overlaps(tester.getRect(brand)),
        isTrue,
      );
      expect(
        tester
            .getTopLeft(find.byKey(const ValueKey('quick-start-language')))
            .dy,
        lessThan(
          tester
              .getTopLeft(find.byKey(const ValueKey('quick-start-theme-mode')))
              .dy,
        ),
      );
      expect(find.byKey(const ValueKey('quick-start-colors')), findsNothing);
      expect(
        find.byKey(const ValueKey('quick-start-sidebar-style')),
        findsNothing,
      );
      await advanceStep(tester);
      await advanceStep(tester);
      expect(find.byKey(const ValueKey('quick-start-step-2')), findsOneWidget);
      expect(services.tasks.tasks, isEmpty);
      expect(services.settings.quickStartDismissed, isFalse);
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
        await tester.pumpWidget(const SizedBox.shrink());
        await shutdownWithPumps(tester, reloaded);
        reloaded.dispose();
        await shutdownWithPumps(tester, services);
      }
    },
  );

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
      expect(find.byKey(const ValueKey('quick-start-step-0')), findsOneWidget);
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

  testWidgets(
    'four setup steps retain illustrations and fixed toolbar navigation',
    (tester) async {
      await mount(tester, width: 600, disableAnimations: true);
      tester.view.physicalSize = const Size(600, 560);
      await tester.pump();
      for (var step = 0; step < 4; step++) {
        expect(find.byKey(ValueKey('quick-start-step-$step')), findsOneWidget);
        expect(
          find.byKey(ValueKey('quick-start-illustration-$step')),
          findsOneWidget,
        );
        expect(find.byType(ui.SegmentedControl<int>), findsNothing);
        for (var index = 0; index < 4; index++) {
          final bar = find.byKey(ValueKey('quick-start-progress-$index'));
          expect(bar, findsOneWidget);
          final group = find
              .ancestor(of: bar, matching: find.byType(Column))
              .first;
          final label = find.descendant(of: group, matching: find.byType(Text));
          expect(
            tester.getBottomLeft(label).dy,
            lessThan(tester.getTopLeft(bar).dy),
          );
        }
        final footer = find.byKey(
          const ValueKey('quick-start-progress-footer'),
        );
        final footerRect = tester.getRect(footer);
        final pageRect = tester.getRect(find.byType(QuickStartPage));
        expect(footerRect.center.dy, greaterThan(pageRect.center.dy));
        expect(footerRect.bottom, lessThanOrEqualTo(pageRect.bottom));
        expect(find.textContaining(RegExp(r'^[1-4]\s*/\s*4$')), findsNothing);
        final action = find.byKey(
          ValueKey(step == 3 ? 'quick-start-finish' : 'quick-start-next'),
        );
        final toolbar = find.byType(ToolbarSearchBar);
        expect(find.descendant(of: toolbar, matching: action), findsOneWidget);
        expect(tester.widget(action), isA<flapp.DashboardIconButton>());
        expect(action.hitTestable(), findsOneWidget);
        expect(
          find.byKey(const ValueKey('quick-start-skip')).hitTestable(),
          findsOneWidget,
        );
        final actionRect = tester.getRect(action);
        final skipRect = tester.getRect(
          find.byKey(const ValueKey('quick-start-skip')),
        );
        expect(actionRect.center.dy, lessThan(280));
        await tester.drag(
          find
              .descendant(
                of: find.byKey(ValueKey('quick-start-step-$step')),
                matching: find.byType(Scrollable),
              )
              .first,
          const Offset(0, -400),
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.getRect(action), actionRect);
        expect(tester.getRect(footer), footerRect);
        expect(
          tester.getRect(find.byKey(const ValueKey('quick-start-skip'))),
          skipRect,
        );
        expect(tester.takeException(), isNull);
        if (step < 3) await advanceStep(tester);
      }
      expect(find.byKey(const ValueKey('quick-start-sources')), findsOneWidget);
      expect(services.settings.quickStartDismissed, isFalse);
      expect(services.tasks.tasks, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'step transitions animate both directions without moving navigation',
    (tester) async {
      await mount(tester);
      final next = find.byKey(const ValueKey('quick-start-next'));
      final footer = find.byKey(const ValueKey('quick-start-progress-footer'));
      final nextRect = tester.getRect(next);
      final footerRect = tester.getRect(footer);
      final switcher = find
          .descendant(
            of: find.byType(QuickStartPage),
            matching: find.byType(PageTransitionSwitcher),
          )
          .first;

      void expectVisibleTransitionFrame() {
        final opacity = <double>[];
        for (final step in [0, 1]) {
          final transition = find
              .ancestor(
                of: find.byKey(ValueKey('quick-start-step-$step')),
                matching: find.byType(flapp.SharedXContentTransition),
              )
              .first;
          final fade = find
              .descendant(of: transition, matching: find.byType(Opacity))
              .first;
          opacity.add(tester.widget<Opacity>(fade).opacity);
        }
        expect(opacity.every((value) => value > 0), isTrue);
        expect(opacity.any((value) => value >= .45), isTrue);
        expect(tester.getRect(next), nextRect);
        expect(tester.getRect(footer), footerRect);
      }

      await tester.tap(next);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('quick-start-step-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('quick-start-step-1')), findsOneWidget);
      expect(tester.widget<PageTransitionSwitcher>(switcher).reverse, isFalse);
      expect(tester.getRect(next), nextRect);
      expect(tester.getRect(footer), footerRect);
      expectVisibleTransitionFrame();
      await tester.pump(const Duration(milliseconds: 125));
      expectVisibleTransitionFrame();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.byKey(const ValueKey('quick-start-step-0')), findsNothing);
      expect(find.byKey(const ValueKey('quick-start-step-1')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('quick-start-back')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.widget<PageTransitionSwitcher>(switcher).reverse, isTrue);
      expect(find.byKey(const ValueKey('quick-start-step-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('quick-start-step-1')), findsOneWidget);
      expect(tester.getRect(next), nextRect);
      expect(tester.getRect(footer), footerRect);
      expectVisibleTransitionFrame();
      await tester.pump(const Duration(milliseconds: 125));
      expectVisibleTransitionFrame();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.byKey(const ValueKey('quick-start-step-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('quick-start-step-1')), findsNothing);
      expect(services.settings.quickStartDismissed, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('wide setup aligns each illustration with its content center', (
    tester,
  ) async {
    await mount(tester, width: 1400, disableAnimations: true);
    for (var step = 0; step < 4; step++) {
      expect(illustrationProgress(tester, step), everyElement(1.0));
      final illustration = find.byKey(
        ValueKey('quick-start-illustration-$step'),
      );
      final content = find.byKey(ValueKey('quick-start-content-$step'));
      expect(content, findsOneWidget);
      expect(
        tester.getCenter(illustration).dy,
        closeTo(tester.getCenter(content).dy, 1),
      );
      if (step < 3) {
        await tester.tap(find.byKey(const ValueKey('quick-start-next')));
        await tester.pump();
      }
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'illustrations enter on each visit but not on settings rebuilds',
    (tester) async {
      await mount(tester);
      expect(illustrationProgress(tester, 0), everyElement(1.0));
      final firstVisit = tester.state(
        find.byKey(const ValueKey('quick-start-illustration-0')),
      );
      for (var step = 1; step < 4; step++) {
        await tester.tap(find.byKey(const ValueKey('quick-start-next')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          illustrationProgress(tester, step).first,
          allOf(greaterThan(0), lessThan(1)),
        );
        await tester.pump(const Duration(milliseconds: 800));
        await tester.pump();
        expect(illustrationProgress(tester, step), everyElement(1.0));
      }

      await tester.tap(
        find.byKey(const ValueKey('quick-start-progress-action-0')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final returned = find.byKey(const ValueKey('quick-start-illustration-0'));
      final returnedState = tester.state(returned);
      expect(returnedState, isNot(same(firstVisit)));
      expect(
        illustrationProgress(tester, 0).first,
        allOf(greaterThan(0), lessThan(1)),
      );
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pump();
      expect(illustrationProgress(tester, 0), everyElement(1.0));

      await tester.runAsync(() => services.settings.set('language', 'en'));
      await tester.pump();
      expect(tester.state(returned), same(returnedState));
      expect(illustrationProgress(tester, 0), everyElement(1.0));
      await tester.pump(const Duration(milliseconds: 100));
      expect(illustrationProgress(tester, 0), everyElement(1.0));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'completed progress returns directly while future steps stay disabled',
    (tester) async {
      await mount(tester, disableAnimations: true);
      await advanceStep(tester);
      await advanceStep(tester);
      for (var index = 0; index < 4; index++) {
        final action = find.byKey(
          ValueKey('quick-start-progress-action-$index'),
        );
        expect(
          tester.widget<ui.PressRegion>(action).onTap,
          index < 2 ? isNotNull : isNull,
        );
      }
      await tester.tap(
        find.byKey(const ValueKey('quick-start-progress-action-3')),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('quick-start-step-2')), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('quick-start-progress-action-0')),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('quick-start-step-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('quick-start-step-2')), findsNothing);
      expect(services.settings.quickStartDismissed, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Back and Next revisit all steps without completing setup', (
    tester,
  ) async {
    await mount(tester, disableAnimations: true);
    expect(find.byType(ui.SegmentedControl<int>), findsNothing);
    for (var step = 1; step < 4; step++) {
      await advanceStep(tester);
      expect(find.byKey(ValueKey('quick-start-step-$step')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('quick-start-step-3')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('quick-start-finish')).hitTestable(),
      findsOneWidget,
    );
    for (var step = 2; step >= 0; step--) {
      final back = find.byKey(const ValueKey('quick-start-back'));
      expect(tester.widget(back), isA<flapp.DashboardIconButton>());
      expect(back.hitTestable(), findsOneWidget);
      await tester.tap(back);
      await tester.pump();
      expect(find.byKey(ValueKey('quick-start-step-$step')), findsOneWidget);
    }
    await advanceStep(tester);
    expect(find.byKey(const ValueKey('quick-start-step-1')), findsOneWidget);
    expect(services.settings.quickStartDismissed, isFalse);
    expect(services.tasks.tasks, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'initialization shows every step and requires a Steam directory',
    (tester) async {
      try {
        await mount(tester, disableAnimations: true);
        await advanceStep(tester);
        await advanceStep(tester);
        final panel = tester.widget<KernelSetupPanel>(
          find.byType(KernelSetupPanel),
        );
        expect(panel.service, same(services.kernelSetup));
        expect(panel.steamAvailable, isFalse);
        for (final step in KernelSetupStep.values) {
          expect(
            find.byKey(ValueKey('kernel-setup-${step.name}')),
            findsOneWidget,
          );
          expect(
            services.kernelSetup.statusOf(step),
            KernelSetupStepStatus.pending,
            reason: step.name,
          );
        }
        expect(
          tester
              .widget<ui.TonalButton>(
                find.byKey(const ValueKey('kernel-setup-all')),
              )
              .onPressed,
          isNull,
        );
        expect(services.tasks.tasks, isEmpty);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await shutdownWithPumps(tester, services);
      }
    },
  );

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
      expect(find.byType(appui.WindowHeader), findsOneWidget);
      Navigator.of(tester.element(find.byType(SteamFilesPage))).pop();
      await settle(tester);
      expect(find.byType(QuickStartPage), findsOneWidget);
      await revealRow(tester, 'installation');
      await tester.tap(find.byKey(const ValueKey('quick-start-installation')));
      await settle(tester);
      expect(
        tester
            .widget<KernelInstallationPage>(find.byType(KernelInstallationPage))
            .services,
        same(services),
      );
      Navigator.of(tester.element(find.byType(KernelInstallationPage))).pop();
      await settle(tester);
      expect(find.byKey(const ValueKey('quick-start-step-1')), findsOneWidget);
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
      await revealRow(tester, 'network');
      await tester.tap(find.byKey(const ValueKey('quick-start-network')));
      await settle(tester);
      expect(
        tester
            .widget<NetworkSettingsPage>(find.byType(NetworkSettingsPage))
            .settings,
        same(services.settings),
      );
      Navigator.of(tester.element(find.byType(NetworkSettingsPage))).pop();
      await settle(tester);
      await advanceStep(tester);
      expect(find.byKey(const ValueKey('quick-start-step-2')), findsOneWidget);
      await revealRow(tester, 'kernel');
      await tester.tap(find.byKey(const ValueKey('quick-start-kernel')));
      await settle(tester);
      final kernel = tester.widget<KernelSettingsPage>(
        find.byType(KernelSettingsPage),
      );
      expect(kernel.service, same(services.kernel));
      expect(kernel.tasks, same(services.tasks));
      expect(kernel.settings, same(services.settings));
      expect(kernel.steamProcess, same(services.library.processActions));
      expect(find.byType(KernelSetupSheet), findsNothing);
      Navigator.of(tester.element(find.byType(KernelSettingsPage))).pop();
      await settle(tester);
      expect(find.byKey(const ValueKey('quick-start-step-2')), findsOneWidget);
      await advanceStep(tester);
      await revealRow(tester, 'sources');
      await tester.tap(find.byKey(const ValueKey('quick-start-sources')));
      await settle(tester);
      expect(
        tester
            .widget<ContentSourcesPage>(find.byType(ContentSourcesPage))
            .registry,
        same(services.contentSources),
      );
      Navigator.of(tester.element(find.byType(ContentSourcesPage))).pop();
      await settle(tester);
      expect(services.settings.quickStartDismissed, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'missing kernel caption opens initialization beside the current step',
    (tester) async {
      await mount(tester, disableAnimations: true);
      await advanceStep(tester);
      expect(find.byKey(const ValueKey('quick-start-step-1')), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('caption-kernel-status-icon')),
      );
      await settle(tester);
      final sheet = find.byType(KernelSetupSheet);
      expect(sheet, findsOneWidget);
      expect(find.byType(flapp.SideSheetScaffold), findsOneWidget);
      expect(tester.widget<KernelSetupSheet>(sheet).services, same(services));
      expect(
        tester
            .widget<KernelSetupPanel>(
              find.descendant(
                of: sheet,
                matching: find.byType(KernelSetupPanel),
              ),
            )
            .service,
        same(services.kernelSetup),
      );
      expect(find.byType(KernelSettingsPage), findsNothing);
      expect(services.tasks.tasks, isEmpty);
      Navigator.of(tester.element(sheet)).pop();
      await settle(tester);
      expect(sheet, findsNothing);
      expect(find.byKey(const ValueKey('quick-start-step-1')), findsOneWidget);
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
        find
            .descendant(
              of: find.byKey(const ValueKey('quick-start-step-0')),
              matching: find.byType(Scrollable),
            )
            .first,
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
