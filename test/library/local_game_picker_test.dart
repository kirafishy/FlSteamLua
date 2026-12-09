import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/features/library/local_game_picker.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

void main() {
  testWidgets('picker scrolls beneath the shared header and bottom fade', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      LocalGameCatalog(
        games: List.generate(
          60,
          (i) => GameEntry(
            appId: 1000 + i,
            name: 'Local game ${i.toString().padLeft(2, '0')}',
            isInstalled: true,
          ),
        ),
        child: TestApp(
          theme: appui.buildAppTheme(),
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: TestPage(child: LocalGamePickerButton(onSelected: (_) {})),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Choose a local game'));
    await tester.pumpAndSettle();
    final sheet = find.byType(flapp.SideSheetScaffold);
    final panel = tester.getRect(sheet);
    final scroll = find.descendant(
      of: sheet,
      matching: find.byType(Scrollable),
    );
    final viewport = tester.getRect(scroll);
    expect(viewport.top, panel.top);
    expect(viewport.bottom, panel.bottom);
    final first = tester.getRect(
      find.byKey(const ValueKey('game-picker-1000')),
    );
    expect(
      first.top,
      greaterThanOrEqualTo(panel.top + flapp.SideSheetScaffold.headerHeight),
    );
    final scrollState = tester.state<ScrollableState>(scroll);
    scrollState.position.jumpTo(140);
    await tester.pumpAndSettle();
    expect(tester.getRect(scroll), viewport);
    expect(
      find.byKey(const ValueKey('side-sheet-header-scrim')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('side-sheet-bottom-fade')),
      findsOneWidget,
    );
    scrollState.position.jumpTo(scrollState.position.maxScrollExtent);
    await tester.pumpAndSettle();
    final last = tester.getRect(find.byKey(const ValueKey('game-picker-1059')));
    expect(last.bottom, lessThanOrEqualTo(panel.bottom - 16));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'local picker merges libraries, searches and keeps manual input',
    (tester) async {
      final controller = TextEditingController(text: '999');
      addTearDown(controller.dispose);
      String? changed;
      GameEntry? picked;
      await tester.pumpWidget(
        LocalGameCatalog(
          games: const [
            GameEntry(appId: 10, name: 'Lua game', luaPath: '10.lua'),
            GameEntry(
              appId: 10,
              name: 'Lua game',
              isInstalled: true,
              installPath: 'fixture/game',
            ),
            GameEntry(appId: 20, name: 'Installed game', isInstalled: true),
            GameEntry(appId: 30, name: 'Remote only'),
            GameEntry(
              appId: 40,
              name: 'Disabled Lua game',
              luaPath: '40.lua.disabled',
              luaEnabled: false,
            ),
          ],
          child: TestApp(
            theme: appui.buildAppTheme(),
            locale: const Locale('en'),
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: TestPage(
              child: SizedBox(
                width: 360,
                child: flapp.FormRow(
                  title: 'AppID',
                  trailing: AppIdPickerField(
                    controller: controller,
                    onChanged: (value) => changed = value,
                    onGamePicked: (game) => picked = game,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('Choose a local game'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('game-picker-10')), findsOneWidget);
      expect(find.byKey(const ValueKey('game-picker-20')), findsOneWidget);
      expect(find.byKey(const ValueKey('game-picker-40')), findsOneWidget);
      expect(find.text('Remote only'), findsNothing);

      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();
      final search = find.descendant(
        of: find.byType(flapp.SideSheetScaffold),
        matching: find.byType(TextField),
      );
      await tester.enterText(search, 'Installed');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('game-picker-20')), findsOneWidget);
      expect(find.byKey(const ValueKey('game-picker-10')), findsNothing);
      await tester.enterText(search, '10');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('game-picker-10')));
      await tester.pumpAndSettle();
      expect(controller.text, '10');
      expect(changed, '10');
      expect(picked?.luaPath, '10.lua');
      expect(picked?.installPath, 'fixture/game');
      expect(picked?.isInstalled, isTrue);

      await tester.enterText(find.byType(TextFormField), '123456');
      expect(controller.text, '123456');
      expect(changed, '123456');
      await tester.tap(find.byTooltip('Choose a local game'));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(flapp.SideSheetScaffold))).pop();
      await tester.pumpAndSettle();
      expect(controller.text, '123456');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'picker uses refreshed catalog and handles an empty local library',
    (tester) async {
      final games = ValueNotifier<List<GameEntry>>(const []);
      final controller = TextEditingController();
      addTearDown(games.dispose);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        ValueListenableBuilder<List<GameEntry>>(
          valueListenable: games,
          builder: (context, value, child) =>
              LocalGameCatalog(games: value, child: child!),
          child: TestApp(
            theme: appui.buildAppTheme(),
            locale: const Locale('en'),
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: TestPage(child: AppIdPickerField(controller: controller)),
          ),
        ),
      );
      await tester.tap(find.byTooltip('Choose a local game'));
      await tester.pumpAndSettle();
      expect(find.text('No Lua library or installed games'), findsOneWidget);
      Navigator.of(tester.element(find.byType(flapp.SideSheetScaffold))).pop();
      await tester.pumpAndSettle();
      games.value = const [
        GameEntry(appId: 50, name: 'Freshly imported', luaPath: '50.lua'),
      ];
      await tester.pump();
      await tester.tap(find.byTooltip('Choose a local game'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('game-picker-50')));
      await tester.pumpAndSettle();
      expect(controller.text, '50');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
