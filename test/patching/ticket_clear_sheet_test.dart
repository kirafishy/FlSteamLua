import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:fl_steam_lua/features/patching/ticket_authorization.dart';
import 'package:fl_steam_lua/features/patching/ticket_clear_sheet.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

void main() {
  testWidgets('clear preview identifies its game and requires confirmation', (
    tester,
  ) async {
    bool? confirmed;
    await tester.pumpWidget(
      TestApp(
        theme: appui.buildAppTheme(),
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        home: TestPage(
          child: Builder(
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
    Navigator.of(tester.element(find.byType(flapp.SideSheetScaffold))).pop();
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
