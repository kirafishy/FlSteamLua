import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/features/content_sources/direct_content_entry_dialog.dart';
import 'package:fl_steam_lua/features/library/local_game_picker.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

void main() {
  testWidgets('direct entry extracts AppID from a Steam store link', (
    tester,
  ) async {
    DirectContentEntryResult? result;
    await tester.pumpWidget(
      TestApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        theme: appui.buildAppTheme(),
        home: TestPage(
          child: Builder(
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

  testWidgets('direct entry selects a local game and keeps manual editing', (
    tester,
  ) async {
    const game = GameEntry(
      appId: 123,
      name: 'Local Lua game',
      luaPath: '123.lua',
    );
    DirectContentEntryResult? result;
    await tester.pumpWidget(
      LocalGameCatalog(
        games: const [game],
        child: TestApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          theme: appui.buildAppTheme(),
          home: TestPage(
            child: Builder(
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
      ),
    );
    await tester.tap(find.byKey(const ValueKey('open-direct-entry')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Choose a local game'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('game-picker-123')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextFormField>(find.byType(TextFormField)).controller!.text,
      '123',
    );
    await tester.tap(find.widgetWithText(TextButton, 'Direct content access'));
    await tester.pumpAndSettle();
    expect(result?.game, same(game));

    await tester.tap(find.byKey(const ValueKey('open-direct-entry')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Choose a local game'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('game-picker-123')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('direct-content-input')),
      'https://store.steampowered.com/app/456/',
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Direct content access'));
    await tester.pumpAndSettle();
    expect(result?.game.appId, 456);
    expect(result?.game.name, isNot(game.name));
    expect(result?.game.luaPath, isNull);
    expect(tester.takeException(), isNull);
  });
}
