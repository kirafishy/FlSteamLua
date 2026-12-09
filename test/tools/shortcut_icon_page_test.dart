import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/tools/shortcut_icon_page.dart';
import 'package:fl_steam_lua/features/tools/shortcut_icon_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

class _Icons extends ShortcutIconService {
  _Icons(SettingsStore settings, String folder)
    : super(
        settings: settings,
        appInfoReader: (_) async => throw StateError('Network forbidden'),
        desktopResolver: () async => folder,
      );
  List<ShortcutIconCandidate> selected = [];
  int refreshes = 0;
  @override
  Future<void> refreshIcons() async {
    refreshes++;
  }

  @override
  Future<ShortcutIconRepairResult> repair(
    List<ShortcutIconCandidate> selected, {
    TaskContext? context,
  }) async {
    this.selected = selected;
    return ShortcutIconRepairResult(
      repaired: selected.map((item) => item.path).toList(),
      failed: const {},
    );
  }
}

void main() {
  testWidgets(
    'scan previews candidates and repair only receives selected shortcuts',
    (tester) async {
      late Directory directory;
      late SettingsStore settings;
      late _Icons icons;
      final tasks = TaskCenter();
      await tester.runAsync(() async {
        directory = await Directory.systemTemp.createTemp(
          'shortcut-icon-page-',
        );
        settings = SettingsStore(AppPaths('${directory.path}/app'));
        for (final id in [10, 20]) {
          await File('${directory.path}/Game $id.url').writeAsString(
            '[InternetShortcut]\r\nURL=steam://rungameid/$id\r\n',
          );
        }
        icons = _Icons(settings, directory.path);
      });
      addTearDown(() async {
        icons.dispose();
        settings.dispose();
        tasks.dispose();
        await directory.delete(recursive: true);
      });
      tester.view.physicalSize = const Size(1100, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        TestApp(
          theme: appui.buildAppTheme().copyWith(
            platform: TargetPlatform.windows,
          ),
          scrollBehavior: const ui.BaseScrollBehavior(),
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          home: ShortcutIconPage(service: icons, tasks: tasks),
        ),
      );
      expect(icons.selected, isEmpty);
      expect(
        tester
            .widget<flapp.DashboardIconButton>(
              find.byKey(const ValueKey('shortcut-icon-refresh-cache')),
            )
            .onPressed,
        isNotNull,
      );
      await tester.tap(
        find.byKey(const ValueKey('shortcut-icon-refresh-cache')),
      );
      await tester.pumpAndSettle();
      expect(icons.refreshes, 1);
      expect(
        tester
            .widget<flapp.DashboardIconButton>(
              find.byKey(const ValueKey('shortcut-icon-repair')),
            )
            .onPressed,
        isNull,
      );
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('shortcut-icon-scan')));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(find.text('Game 10'), findsOneWidget);
      expect(find.text('Game 20'), findsOneWidget);
      final scrollBar = find.descendant(
        of: find.byType(ListView),
        matching: find.byType(ui.Scrollbar),
      );
      expect(scrollBar, findsOneWidget);
      expect(
        tester.getRect(scrollBar).right,
        tester.getRect(find.byType(flapp.AppScaffold)).right,
      );
      expect(icons.selected, isEmpty);
      await tester.tap(find.byKey(const ValueKey('shortcut-icon-20-Game 20')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('shortcut-icon-repair')));
      await tester.pumpAndSettle();
      expect(icons.selected.map((item) => item.appId), [10]);
      expect(find.textContaining('Completed'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
