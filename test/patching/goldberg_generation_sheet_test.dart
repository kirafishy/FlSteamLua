import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:async';

import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/patching/goldberg_game_info_service.dart';
import 'package:fl_steam_lua/features/patching/goldberg_generation_sheet.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

Finder _key(String value) => find.byKey(ValueKey(value));

Widget _sheet({
  required Future<GoldbergGenerationReport> result,
  required TaskCenter tasks,
  required TaskProgress task,
}) => TestApp(
  theme: appui.buildAppTheme(),
  locale: const Locale('en'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: appLocalizationsDelegates,
  home: TestPage(
    child: Align(
      alignment: Alignment.topRight,
      child: SizedBox(
        width: 500,
        child: GoldbergGenerationSheet(
          result: result,
          tasks: tasks,
          task: task,
        ),
      ),
    ),
  ),
);

const _report = GoldbergGenerationReport(
  GoldbergGameInfoResult(
    files: {},
    assets: {},
    parts: [
      GoldbergInfoPart(
        GoldbergInfoKind.application,
        GoldbergInfoStatus.complete,
        2,
      ),
      GoldbergInfoPart(
        GoldbergInfoKind.inventory,
        GoldbergInfoStatus.unavailable,
        0,
        issue: GoldbergInfoIssue.sourceUnavailable,
      ),
    ],
  ),
  3,
);

void main() {
  Future<void> mount(
    WidgetTester tester,
    Future<GoldbergGenerationReport> result,
    TaskCenter tasks,
    TaskProgress task,
  ) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_sheet(result: result, tasks: tasks, task: task));
    await tester.pump();
  }

  testWidgets(
    'reopened generation sheet keeps the same live task and completed compact report',
    (tester) async {
      final tasks = TaskCenter();
      final context = tasks.begin('Generate fixture definitions');
      final pending = Completer<GoldbergGenerationReport>();
      context.reportProgress('Achievement definitions', .3);
      await mount(tester, pending.future, tasks, context.task);
      expect(find.text('30%'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      context.reportProgress('Item definitions', .55);
      await tester.pumpWidget(
        _sheet(result: pending.future, tasks: tasks, task: context.task),
      );
      await tester.pump();
      expect(find.text('55%'), findsOneWidget);
      expect(find.text('Item definitions'), findsOneWidget);
      expect(tasks.tasks.single, same(context.task));

      await tester.pumpWidget(const SizedBox.shrink());
      tasks.complete(context);
      pending.complete(_report);
      await tester.pump();
      await tester.pumpWidget(
        _sheet(result: pending.future, tasks: tasks, task: context.task),
      );
      await tester.pumpAndSettle();
      final texts = tester.element(_key('goldberg-generation-sheet')).l10n;
      expect(find.text(texts.goldbergGeneratePartial), findsOneWidget);
      expect(find.text(texts.goldbergGenerateStaged(3)), findsOneWidget);
      expect(find.byType(ui.LinearProgressIndicator), findsNothing);
      expect(find.byType(ui.ActivityIndicator), findsNothing);
      for (final kind in ['application', 'inventory']) {
        final row = _key('goldberg-generation-$kind');
        expect(row, findsOneWidget);
        expect(tester.widget<ui.DecorationListItem>(row).subtitle, isNull);
      }
      expect(find.text(texts.goldbergGenerateHint), findsNothing);
      expect(find.text(texts.goldbergGenerateUnavailable), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      tasks.dispose();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
