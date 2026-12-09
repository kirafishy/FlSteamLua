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
}
