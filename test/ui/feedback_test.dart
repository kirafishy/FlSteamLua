import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/dialogs.dart' as appui;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:fl_steam_lua/app/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

void main() {
  Future<void> pumpApp(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      TestApp(
        theme: appui.buildAppTheme(),
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: flapp.StatusManager(child: child),
      ),
    );
  }

  testWidgets('FlClash feedback stacks, acts and dismisses', (tester) async {
    var acted = 0;
    await pumpApp(
      tester,
      TestPage(
        child: Builder(
          builder: (context) => Column(
            children: [
              TextButton(
                onPressed: () => context.showFeedback(
                  '保存成功',
                  level: flapp.MessageLevel.success,
                ),
                child: const Text('success'),
              ),
              TextButton(
                onPressed: () => context.showFeedback(
                  '操作失败',
                  level: flapp.MessageLevel.error,
                  actionState: flapp.MessageActionState(
                    actionText: '重试',
                    action: () => acted++,
                  ),
                ),
                child: const Text('error'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text('success'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('保存成功'), findsOneWidget);
    await tester.tap(find.text('error'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('操作失败'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(acted, 1);
  });

  testWidgets('showAction reports through the FlClash feedback layer', (
    tester,
  ) async {
    await pumpApp(
      tester,
      TestPage(
        child: Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                showAction(context, () async => throw StateError('boom')),
            child: const Text('run'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('run'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('boom'), findsNothing);
    expect(find.text('操作未完成，可查看详情了解原因。'), findsOneWidget);
    await tester.tap(find.text('详情'));
    await tester.pumpAndSettle();
    expect(find.textContaining('boom'), findsOneWidget);
  });

  testWidgets('AppDialogs confirm uses the shared FlClash dialog route', (
    tester,
  ) async {
    bool? result;
    await pumpApp(
      tester,
      TestPage(
        child: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await appui.AppDialogs.confirm(
                context,
                title: '确认',
                message: '继续操作？',
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.byType(ui.AlertDialog), findsOneWidget);
    await tester.tap(find.text('确认').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(result, isTrue);
  });

  testWidgets('dialog actions keep long labels responsive and legible', (
    tester,
  ) async {
    await pumpApp(
      tester,
      TestPage(
        child: Builder(
          builder: (context) => TextButton(
            onPressed: () => ui.showFloatingDialog<void>(
              context: context,
              child: Builder(
                builder: (context) => ui.AlertDialog(
                  title: '确认',
                  destructive: true,
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancel the entire operation'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text(
                        'Apply this change to every selected item',
                      ),
                    ),
                  ],
                  child: const Text('继续操作？'),
                ),
              ),
            ),
            child: const Text('open-long-actions'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-long-actions'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));

    final plain = tester.getRect(find.byType(TextButton).last);
    final filled = tester.getRect(find.byType(FilledButton));
    expect(plain.width, closeTo(filled.width, 0.1));
    expect(plain.height, closeTo(filled.height, 0.1));
    expect(plain.height, greaterThanOrEqualTo(48));
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Cancel the entire operation'));
    await tester.pump(const Duration(milliseconds: 450));
  });
}
