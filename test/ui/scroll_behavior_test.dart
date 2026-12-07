import 'package:fl_steam_lua/l10n/app_localizations.dart';
import 'package:fl_steam_lua/ui/scaffold.dart';
import 'package:fl_steam_lua/ui/side_sheet.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pumpHost(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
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
    await pumpHost(tester, CommonScaffold(title: 'Test', body: body));

    final scrollable = tester.getRect(find.byType(ListView));
    expect(scrollable.left, 0);
    expect(scrollable.right, 800);
  });

  testWidgets('side sheet content keeps the full layout width', (tester) async {
    await pumpHost(tester, SideSheetScaffold(title: 'Test', body: body));

    final scrollable = tester.getRect(find.byType(ListView));
    expect(scrollable.left, 0);
    expect(scrollable.right, 800);
  });
}
