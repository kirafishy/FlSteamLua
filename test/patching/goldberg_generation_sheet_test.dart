import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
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
    'running generation shows live phase progress animation and cancellation',
    (tester) async {
      final tasks = TaskCenter();
      final context = tasks.begin('Generate fixture definitions');
      final pending = Completer<GoldbergGenerationReport>();
      await mount(tester, pending.future, tasks, context.task);
      final phase = _key('goldberg-generation-phase');
      final progress = _key('goldberg-generation-progress');
      final texts = tester.element(phase).l10n;

      expect(tester.widget<Text>(phase).data, texts.goldbergGenerateInfo);
      expect(tester.widget<ui.LinearProgressIndicator>(progress).value, isNull);
      expect(find.byType(ui.ActivityIndicator), findsOneWidget);
      expect(_key('goldberg-generation-percent'), findsNothing);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.binding.hasScheduledFrame, isTrue);

      context.reportProgress('DLC definitions', .25);
      await tester.pump();
      expect(tester.widget<Text>(phase).data, 'DLC definitions');
      expect(tester.widget<ui.LinearProgressIndicator>(progress).value, .25);
      expect(find.text('25%'), findsOneWidget);

      context.reportProgress('Controller configuration', .75);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final fraction = tester.widget<FractionallySizedBox>(
        find.descendant(
          of: progress,
          matching: find.byType(FractionallySizedBox),
        ),
      );
      expect(fraction.widthFactor, greaterThan(.25));
      expect(fraction.widthFactor, lessThan(.75));
      expect(tester.widget<Text>(phase).data, 'Controller configuration');
      expect(find.text('75%'), findsOneWidget);

      final panel = tester.getRect(_key('goldberg-generation-progress-panel'));
      final header = tester.getRect(_key('goldberg-generation-sheet'));
      expect(
        panel.top,
        greaterThanOrEqualTo(header.top + flapp.SideSheetScaffold.headerHeight),
      );
      expect(panel.contains(tester.getCenter(progress)), isTrue);
      await tester.tap(_key('goldberg-generation-cancel'));
      await tester.pump();
      expect(context.task.cancellationRequested, isTrue);
      expect(tester.widget<Text>(phase).data, texts.cancelling);
      expect(
        tester
            .widget<ui.TonalButton>(_key('goldberg-generation-cancel'))
            .onPressed,
        isNull,
      );

      tasks.cancelManual(context);
      pending.completeError(const TaskCancelled());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text(texts.operationCancelled), findsOneWidget);
      expect(find.byType(ui.ActivityIndicator), findsNothing);
      expect(progress, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      tasks.dispose();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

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
