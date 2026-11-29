import 'package:fl_steam_lua/features/library/steam_account_picker.dart';
import 'package:fl_steam_lua/ui/localization.dart';
import 'package:fl_steam_lua/ui/theme.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('account picker searches identities and preserves cancellation', (
    tester,
  ) async {
    String? selected = '42';
    final accounts = [
      for (var i = 42; i < 50; i++)
        SteamAccountOption(
          id: '$i',
          name: 'Persona $i',
          accountName: 'login$i',
          steamId: '${76561197960265728 + i}',
        ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SteamAccountSelectorButton(
              accounts: accounts,
              selectedId: selected,
              allowAll: true,
              onSelected: (id) => setState(() => selected = id),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(SteamAccountSelectorButton));
    await tester.pumpAndSettle();
    expect(find.text('All accounts'), findsOneWidget);
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'login43');
    await tester.pumpAndSettle();
    expect(find.text('Persona 43'), findsOneWidget);
    expect(find.text('Persona 42'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('steam-account-option-43')));
    await tester.pumpAndSettle();
    expect(selected, '43');
    expect(
      find.byKey(const ValueKey('steam-account-avatar-43')),
      findsOneWidget,
    );

    await tester.tap(find.byType(SteamAccountSelectorButton));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(ui.SideSheetScaffold))).pop();
    await tester.pumpAndSettle();
    expect(selected, '43');

    await tester.tap(find.byType(SteamAccountSelectorButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All accounts'));
    await tester.pumpAndSettle();
    expect(selected, '');
    expect(tester.takeException(), isNull);
  });
}
