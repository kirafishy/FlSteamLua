import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flapp_ui/flapp_ui.dart' as flapp;

import '../helpers/prism_test_app.dart';

void main() {
  Future<void> pumpHost(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      TestApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        theme: ThemeData(platform: TargetPlatform.windows),
        home: page,
      ),
    );
    await tester.pump();
  }

  final body = ListView(children: const [SizedBox(height: 2000)]);

  testWidgets('common page content keeps the full layout width', (
    tester,
  ) async {
    await pumpHost(tester, flapp.AppScaffold(title: 'Test', body: body));

    final scrollable = tester.getRect(find.byType(ListView));
    expect(scrollable.left, 0);
    expect(scrollable.right, 800);
  });

  testWidgets('side sheet content keeps the full layout width', (tester) async {
    await pumpHost(tester, flapp.SideSheetScaffold(title: 'Test', body: body));

    final scrollable = tester.getRect(find.byType(ListView));
    expect(scrollable.left, 0);
    expect(scrollable.right, 800);
  });
}
