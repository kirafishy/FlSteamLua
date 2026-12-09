import 'package:prism_ui/prism_ui.dart' as ui;

import 'dart:io';
import 'dart:ui' as graphics;

import 'package:fl_steam_lua/app/app_services.dart';
import 'package:fl_steam_lua/app/dashboard_page.dart';
import 'package:fl_steam_lua/app/library_page.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/main.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

class _CountingLibrary extends LibraryService {
  _CountingLibrary(AppPaths paths)
    : super(paths: paths, settings: SettingsStore(paths));
  int avatarQueries = 0;
  @override
  List<SteamLocalAccount> get accounts => const [
    SteamLocalAccount(
      steamId: '1',
      accountName: 'fixture',
      personaName: 'Fixture',
      mostRecent: true,
    ),
  ];
  @override
  String? avatarPath(SteamLocalAccount account) {
    avatarQueries++;
    return null;
  }
}

class _Services extends AppServices {
  _Services(super.paths) : fixtureLibrary = _CountingLibrary(paths);
  final _CountingLibrary fixtureLibrary;
  @override
  LibraryService get library => fixtureLibrary;
  @override
  void dispose() {
    super.library.dispose();
    fixtureLibrary.settings.dispose();
    super.dispose();
  }
}

void main() {
  testWidgets('home card transition overlays retained pages inside viewport', (
    tester,
  ) async {
    late Directory root;
    late _Services services;
    await tester.runAsync(() async {
      final tests = Directory('${Directory.current.path}/.temp/tests');
      await tests.create(recursive: true);
      root = await tests.createTemp('sidebar-edges-');
      services = _Services(AppPaths(root.path));
      await services.settings.set('quickStartDismissed', true);
      await services.settings.set('autoCheckUpdates', false);
      await services.settings.set('autoCheckKernelUpdate', false);
      await services.settings.set('themeFollowSystem', false);
      await services.settings.set('theme', 'light');
      await services.settings.set('sidebarBlur', true);
      await services.settings.set('tabAnimation', 'slide');
    });
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final capture = GlobalKey();

    Future<void> select(String label) async {
      await tester.tap(
        find
            .descendant(
              of: find.byType(ui.NavigationSidebar),
              matching: find.byTooltip(label),
            )
            .hitTestable(),
      );
      await tester.pump();
    }

    Future<void> retainColoredPage(Finder rootPage, Color color) async {
      Navigator.of(tester.element(rootPage)).push(
        PageRouteBuilder<void>(
          transitionDuration: Duration.zero,
          reverseTransitionDuration: Duration.zero,
          pageBuilder: (_, _, _) => ColoredBox(color: color),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<Color> sample(Offset point) async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(capture),
      );
      final local = boundary.globalToLocal(point);
      return (await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        try {
          final data = (await image.toByteData(
            format: graphics.ImageByteFormat.rawRgba,
          ))!;
          final offset =
              (local.dy.floor() * image.width + local.dx.floor()) * 4;
          return Color.fromARGB(
            data.getUint8(offset + 3),
            data.getUint8(offset),
            data.getUint8(offset + 1),
            data.getUint8(offset + 2),
          );
        } finally {
          image.dispose();
        }
      }))!;
    }

    try {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appServicesProvider.overrideWithValue(services)],
          child: RepaintBoundary(key: capture, child: const FlSteamLuaApp()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await retainColoredPage(
        find.byType(DashboardPage),
        const Color(0xffff0000),
      );
      await select('库');
      await tester.pump(const Duration(milliseconds: 400));
      await retainColoredPage(
        find.byType(LibraryPage),
        const Color(0xff0000ff),
      );
      await select('面板主页');
      await tester.pump(const Duration(milliseconds: 400));

      final pages = find.byType(PageView).first;
      final bounds = tester.getRect(pages);
      for (final label in ['库', '面板主页']) {
        await select(label);
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.getRect(pages), bounds);
        final covered = await sample(
          Offset(bounds.left + 1, bounds.center.dy),
        );
        expect(
          covered.r,
          greaterThan(.8),
          reason: '$label must retain the red page under the blue card',
        );
        expect(covered.g, 0);
        expect(covered.b, 0);
        expect(
          (await sample(Offset(bounds.right - 2, bounds.center.dy)))
              .toARGB32(),
          0xff0000ff,
        );
        final outside = await sample(
          Offset(bounds.left - 2, bounds.center.dy),
        );
        expect(outside.g, greaterThan(.1));
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await services.shutdown();
        services.dispose();
        await root.delete(recursive: true);
      });
    }
  });

  testWidgets(
    'persisting sidebar expansion does not start a theme transition',
    (tester) async {
      late Directory root;
      late _Services services;
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('sidebar-theme-');
        services = _Services(AppPaths(root.path));
        await services.settings.set('quickStartDismissed', true);
        await services.settings.set('autoCheckUpdates', false);
        await services.settings.set('themeFollowSystem', false);
      });
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [appServicesProvider.overrideWithValue(services)],
            child: const FlSteamLuaApp(),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        final before = tester.widget<TestApp>(find.byType(TestApp));
        final beforeWidth = tester
            .getSize(find.byType(ui.NavigationSidebar))
            .width;
        await tester.runAsync(() async {
          tester
              .widget<ui.NavigationSidebar>(find.byType(ui.NavigationSidebar))
              .onToggle!();
          await Future<void>.delayed(const Duration(milliseconds: 30));
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        final startWidth = tester
            .getSize(find.byType(ui.NavigationSidebar))
            .width;
        final after = tester.widget<TestApp>(find.byType(TestApp));
        expect(identical(before.theme, after.theme), isTrue);
        expect(identical(before.darkTheme, after.darkTheme), isTrue);
        expect(startWidth, greaterThan(beforeWidth));
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          tester.getSize(find.byType(ui.NavigationSidebar)).width,
          closeTo(220, .1),
        );
        await tester.runAsync(
          () => services.settings.set('themeSeed', 0xffb22070),
        );
        await tester.pump();
        final changed = tester.widget<TestApp>(find.byType(TestApp));
        expect(identical(after.theme, changed.theme), isFalse);
        expect(identical(after.darkTheme, changed.darkTheme), isFalse);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() async {
          await services.shutdown();
          services.dispose();
          await root.delete(recursive: true);
        });
      }
    },
  );

  testWidgets(
    'hidden library does not relayout during sidebar or window resize',
    (tester) async {
      late Directory root;
      late _Services services;
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('sidebar-performance-');
        services = _Services(AppPaths(root.path));
        await services.settings.set('quickStartDismissed', true);
        await services.settings.set('autoCheckUpdates', false);
        await services.settings.set('autoCheckKernelUpdate', false);
      });
      var hiddenLayouts = 0;
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [appServicesProvider.overrideWithValue(services)],
            child: const FlSteamLuaApp(),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        Future<void> navigate(String label) async {
          await tester.tap(
            find
                .descendant(
                  of: find.byType(ui.NavigationSidebar),
                  matching: find.byTooltip(label),
                )
                .hitTestable(),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 600));
        }

        await navigate('库');
        Navigator.of(tester.element(find.byType(LibraryPage))).push(
          FadePageRoute<void>(
            builder: (_) => LayoutBuilder(
              builder: (_, constraints) {
                hiddenLayouts++;
                return ListView.builder(
                  itemCount: 500,
                  itemBuilder: (_, index) =>
                      SizedBox(height: 48, child: Text('Fixture game $index')),
                );
              },
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        await navigate('面板主页');
        final before = hiddenLayouts;
        final avatarsBefore = services.fixtureLibrary.avatarQueries;
        // Persist in the real async zone before shutdown waits for this write.
        await tester.runAsync(() async {
          await tester.tap(find.byKey(const ValueKey('sidebar-toggle')));
          await services.settings.flush();
        });
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        final expansionLayouts = hiddenLayouts - before;
        final expansionAvatars =
            services.fixtureLibrary.avatarQueries - avatarsBefore;
        for (var width = 1260; width >= 1000; width -= 20) {
          tester.view.physicalSize = Size(width.toDouble(), 820);
          await tester.pump(const Duration(milliseconds: 16));
        }
        final resizeLayouts = hiddenLayouts - before - expansionLayouts;
        expect(
          expansionAvatars,
          lessThanOrEqualTo(2),
          reason: 'Avatar filesystem lookup must not run every animation frame',
        );
        expect(
          expansionLayouts,
          0,
          reason:
              'Sidebar animation must not relayout retained invisible pages',
        );
        expect(
          resizeLayouts,
          0,
          reason: 'Resizing the window must not repeatedly lay out hidden navigation stacks',
        );
        tester
            .widget<ui.NavigationSidebar>(find.byType(ui.NavigationSidebar))
            .onSelected(1);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.text('Fixture game 0'), findsOneWidget);
        expect(hiddenLayouts, greaterThan(before));
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() async {
          await services.shutdown();
          services.dispose();
          await root.delete(recursive: true);
        });
      }
    },
  );
}
