import 'dart:async';

import 'package:fl_steam_lua/core/steam_process_actions.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/kernel/kernel_setup_panel.dart';
import 'package:fl_steam_lua/features/kernel/kernel_setup_service.dart';
import 'package:fl_steam_lua/l10n/app_localizations.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Backend implements KernelSetupBackend {
  final completed = <KernelSetupStep>{};
  final calls = <KernelSetupStep>[];
  bool fail = false;
  bool supports760 = true;
  Completer<void>? pending;
  TaskContext? activeContext;

  @override
  Future<KernelSetupSnapshot> inspect() async => KernelSetupSnapshot(
    kernelInstalled: completed.contains(KernelSetupStep.kernelInstall),
    kernelEnabled: completed.contains(KernelSetupStep.kernelEnable),
    cloudInstalled: completed.contains(KernelSetupStep.cloudInstall),
    cloudEnabled: completed.contains(KernelSetupStep.cloudEnable),
    steam760Selected: completed.contains(KernelSetupStep.steam760),
    supportsSteam760:
        supports760 && completed.contains(KernelSetupStep.cloudInstall),
  );

  @override
  Future<void> perform(KernelSetupStep step, {TaskContext? context}) async {
    calls.add(step);
    if (fail) throw StateError('Fixture setup failure');
    activeContext = context;
    if (pending != null) await pending!.future;
    context?.checkCancelled();
    completed.add(step);
  }
}

void main() {
  late _Backend backend;
  late KernelSetupService service;
  late TaskCenter tasks;
  final texts = lookupAppLocalizations(const Locale('en'));

  setUp(() {
    backend = _Backend();
    service = KernelSetupService.withBackend(backend);
    tasks = TaskCenter();
  });
  tearDown(() {
    service.dispose();
    tasks.dispose();
  });

  Future<void> show(WidgetTester tester, {bool steamAvailable = true}) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await service.refresh();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  KernelSetupPanel(
                    service: service,
                    tasks: tasks,
                    steamAvailable: steamAvailable,
                    steamProcess: SteamProcessActions(
                      isRunning: () async => false,
                      start: () async {},
                      stop: () async {},
                      restart: () async {},
                    ),
                  ),
                  const SizedBox(
                    key: ValueKey('after-setup-panel'),
                    height: 40,
                    width: double.infinity,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder row(KernelSetupStep step) =>
      find.byKey(ValueKey('kernel-setup-${step.name}'));
  Finder button(KernelSetupStep step) =>
      find.descendant(of: row(step), matching: find.byType(ui.TonalButton));

  testWidgets(
    'completed steps show checks and pending actions respect dependencies',
    (tester) async {
      backend.completed.add(KernelSetupStep.kernelInstall);
      await show(tester);
      expect(
        find.descendant(
          of: row(KernelSetupStep.kernelInstall),
          matching: find.byType(ui.SelectionCheck),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<ui.TonalButton>(button(KernelSetupStep.kernelEnable))
            .onPressed,
        isNotNull,
      );
      expect(
        tester
            .widget<ui.TonalButton>(button(KernelSetupStep.cloudInstall))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<ui.TonalButton>(button(KernelSetupStep.steam760))
            .onPressed,
        isNull,
      );
      expect(find.text(texts.setupProgress(1, 5)), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'unsupported 760 is skipped without an action or unfinished progress',
    (tester) async {
      backend.supports760 = false;
      backend.completed.addAll([
        KernelSetupStep.kernelInstall,
        KernelSetupStep.kernelEnable,
        KernelSetupStep.cloudInstall,
        KernelSetupStep.cloudEnable,
      ]);
      await show(tester);

      expect(find.text(texts.setupProgress(4, 4)), findsOneWidget);
      expect(find.text(texts.setupSteam760Skipped), findsOneWidget);
      expect(button(KernelSetupStep.steam760), findsNothing);
      expect(
        find.descendant(
          of: row(KernelSetupStep.steam760),
          matching: find.byType(ui.SelectionCheck),
        ),
        findsNothing,
      );
      expect(
        tester
            .widget<ui.CommonProgressBar>(find.byType(ui.CommonProgressBar))
            .value,
        1,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'single-step failure exposes retry and succeeds on the second attempt',
    (tester) async {
      backend.fail = true;
      await show(tester);
      await tester.tap(button(KernelSetupStep.kernelInstall));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: row(KernelSetupStep.kernelInstall),
          matching: find.text(texts.retry),
        ),
        findsOneWidget,
      );
      backend.fail = false;
      await tester.tap(button(KernelSetupStep.kernelInstall));
      await tester.pumpAndSettle();
      expect(backend.calls, [
        KernelSetupStep.kernelInstall,
        KernelSetupStep.kernelInstall,
      ]);
      expect(
        find.descendant(
          of: row(KernelSetupStep.kernelInstall),
          matching: find.byType(ui.SelectionCheck),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cancelling one-click confirmation does not execute setup', (
    tester,
  ) async {
    await show(tester);
    await tester.tap(find.byKey(const ValueKey('kernel-setup-all')));
    await tester.pumpAndSettle();
    expect(find.text(texts.setupAllConfirm), findsOneWidget);
    await tester.tap(find.text(texts.cancel));
    await tester.pumpAndSettle();
    expect(backend.calls, isEmpty);
    expect(tasks.tasks, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('running setup keeps the panel and five rows in place', (
    tester,
  ) async {
    backend.pending = Completer<void>();
    await show(tester);
    final panel = find.byType(KernelSetupPanel);
    final all = find.byKey(const ValueKey('kernel-setup-all'));
    final panelRect = tester.getRect(panel);
    final allRect = tester.getRect(all);
    final rowRects = {
      for (final step in KernelSetupStep.values)
        step: tester.getRect(row(step)),
    };
    final initialRows = tester
        .widgetList<ui.DecorationListItem>(find.byType(ui.DecorationListItem))
        .map((item) => item.key)
        .toList();
    expect(initialRows, hasLength(5));

    void expectStableLayout() {
      expect(tester.getRect(panel), panelRect);
      for (final step in KernelSetupStep.values) {
        expect(tester.getRect(row(step)), rowRects[step]);
      }
      expect(
        tester
            .widgetList<ui.DecorationListItem>(
              find.byType(ui.DecorationListItem),
            )
            .map((item) => item.key),
        initialRows,
      );
    }

    await tester.tap(all);
    await tester.pumpAndSettle();
    await tester.tap(find.text(texts.continueLabel));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(service.busy, isTrue);
    expect(service.activeStep, KernelSetupStep.kernelInstall);
    final cancel = tester.widget<ui.TonalButton>(all);
    expect(cancel.label, texts.cancel);
    expect(cancel.onPressed, isNotNull);
    expect(tester.getRect(all).topRight, allRect.topRight);
    expect(tester.getRect(all).height, allRect.height);
    expectStableLayout();

    backend.activeContext!.report(
      'Downloading the latest core release from a long source name '
      'with additional transfer information that must remain on one line',
      0.4,
    );
    await tester.pump(const Duration(milliseconds: 100));
    final runningRow = tester.widget<ui.DecorationListItem>(
      row(KernelSetupStep.kernelInstall),
    );
    final message = runningRow.subtitle! as Text;
    expect(message.data, backend.activeContext!.task.message);
    expect(message.maxLines, 1);
    expect(message.overflow, TextOverflow.ellipsis);
    expectStableLayout();

    backend.pending!.complete();
    await tester.pumpAndSettle();
    expect(service.complete, isTrue);
    expect(service.busy, isFalse);
    expect(tester.widget<ui.TonalButton>(all).label, texts.setupAll);
    expect(tester.getRect(all), allRect);
    expectStableLayout();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('missing Steam directory disables setup actions', (tester) async {
    await show(tester, steamAvailable: false);
    expect(
      tester
          .widget<ui.TonalButton>(
            find.byKey(const ValueKey('kernel-setup-all')),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<ui.TonalButton>(button(KernelSetupStep.kernelInstall))
          .onPressed,
      isNull,
    );
    expect(find.text(texts.selectYourSteamFolderInSettingsFirst), findsNothing);
    final hint = find.ancestor(
      of: find.byKey(const ValueKey('kernel-setup-all')),
      matching: find.byType(ui.CommonTooltip),
    );
    expect(
      tester.widget<ui.CommonTooltip>(hint).message,
      texts.selectYourSteamFolderInSettingsFirst,
    );
  });

  testWidgets(
    'Steam availability does not move the panel or following content',
    (tester) async {
      await show(tester, steamAvailable: false);
      final panel = find.byType(KernelSetupPanel);
      final lastRow = row(KernelSetupStep.values.last);
      final following = find.byKey(const ValueKey('after-setup-panel'));
      final panelState = tester.state(panel);
      final panelRect = tester.getRect(panel);
      final lastRowRect = tester.getRect(lastRow);
      final followingRect = tester.getRect(following);

      await show(tester, steamAvailable: true);

      expect(tester.state(panel), same(panelState));
      expect(tester.getRect(panel), panelRect);
      expect(tester.getRect(lastRow), lastRowRect);
      expect(tester.getRect(following), followingRect);
      expect(
        find.text(texts.selectYourSteamFolderInSettingsFirst),
        findsNothing,
      );
      final all = find.byKey(const ValueKey('kernel-setup-all'));
      final hint = find.ancestor(
        of: all,
        matching: find.byType(ui.CommonTooltip),
      );
      expect(tester.widget<ui.CommonTooltip>(hint).message, isEmpty);
      expect(tester.widget<ui.TonalButton>(all).onPressed, isNotNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
