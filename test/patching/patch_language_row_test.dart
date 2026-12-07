import 'package:fl_steam_lua/features/patching/patch_language_row.dart';
import 'package:fl_steam_lua/ui/localization.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('language presets include Chinese and keep manual entry', (
    tester,
  ) async {
    final controller = TextEditingController(text: 'custom_language');
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ui.buildAppTheme(),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 360,
              child: PatchLanguageRow(
                title: 'Language',
                controller: controller,
              ),
            ),
          ),
        ),
      ),
    );
    final picker = find.byKey(const ValueKey('patch-language-choose'));
    await tester.tap(picker);
    await tester.pumpAndSettle();
    expect(find.text('Simplified Chinese'), findsOneWidget);
    expect(find.text('Traditional Chinese'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);
    await tester.tap(find.text('Simplified Chinese'));
    await tester.pumpAndSettle();
    expect(controller.text, 'schinese');
    await tester.enterText(find.byType(TextFormField), 'custom_language');
    await tester.pump();
    expect(controller.text, 'custom_language');
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Traditional Chinese'));
    await tester.pumpAndSettle();
    expect(controller.text, 'tchinese');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
