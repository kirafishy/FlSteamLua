import 'package:fl_steam_lua/features/content_sources/direct_content_entry_dialog.dart';
import 'package:fl_steam_lua/l10n/app_localizations.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('direct entry extracts AppID from a Steam store link', (
    tester,
  ) async {
    DirectContentEntryResult? result;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        theme: ui.buildAppTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              key: const ValueKey('open-direct-entry'),
              onPressed: () async {
                result = await showDirectContentEntryDialog(context);
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('open-direct-entry')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('direct-content-input')).first,
      'https://store.steampowered.com/app/4115450/',
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Direct content access'));
    await tester.pumpAndSettle();

    expect(result?.game.appId, 4115450);
  });
}
