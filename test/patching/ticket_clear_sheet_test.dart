import 'package:fl_steam_lua/features/patching/ticket_authorization.dart';
import 'package:fl_steam_lua/features/patching/ticket_clear_sheet.dart';
import 'package:fl_steam_lua/ui/localization.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('clear preview identifies its game and requires confirmation', (
    tester,
  ) async {
    bool? confirmed;
    await tester.pumpWidget(
      MaterialApp(
        theme: ui.buildAppTheme(),
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                confirmed = await showTicketClearSheet(
                  context,
                  plan: const TicketClearPlan(
                    appId: 480,
                    before: TicketCredentials(steamId: '76561197960265770'),
                    lua: [],
                  ),
                  gameName: 'Fixture game',
                  stopSteam: false,
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Fixture game'), findsOneWidget);
    expect(find.text('AppID 480'), findsOneWidget);
    expect(find.text('SteamID'), findsOneWidget);
    expect(
      find.text(r'HKEY_CURRENT_USER\Software\Valve\Steam\Apps\480'),
      findsOneWidget,
    );
    expect(confirmed, isNull);
    Navigator.of(tester.element(find.byType(ui.SideSheetScaffold))).pop();
    await tester.pumpAndSettle();
    expect(confirmed, isNull);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ticket-clear')));
    await tester.pumpAndSettle();
    expect(confirmed, isTrue);
    expect(tester.takeException(), isNull);
  });
}
