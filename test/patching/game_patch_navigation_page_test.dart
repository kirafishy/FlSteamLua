import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/features/patching/game_patch_navigation_page.dart';
import 'package:fl_steam_lua/ui/localization.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('patch navigation exposes download, local and Goldberg entries', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final opened = <String>[];
    final game = const GameEntry(
      appId: 123,
      name: 'Installed game',
      installPath: 'C:/Steam/steamapps/common/Game',
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: GamePatchNavigationPage(
          game: game,
          games: [game],
          onOpenDownloads: (_) => opened.add('downloads'),
          onOpenLocalPatches: (_) => opened.add('local'),
          onOpenGoldberg: (selected) =>
              opened.add('goldberg:${selected.appId}'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('patch-navigation-downloads')), findsOneWidget);
    expect(find.byKey(const ValueKey('patch-navigation-local')), findsOneWidget);
    expect(find.byKey(const ValueKey('patch-navigation-goldberg')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('patch-navigation-downloads')));
    await tester.tap(find.byKey(const ValueKey('patch-navigation-local')));
    await tester.tap(find.byKey(const ValueKey('patch-navigation-goldberg')));
    expect(opened, ['downloads', 'local', 'goldberg:123']);
  });

  testWidgets('Goldberg entry is disabled when no installed game is available', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: GamePatchNavigationPage(
          onOpenDownloads: (_) {},
          onOpenLocalPatches: (_) {},
          onOpenGoldberg: (_) => fail('No game is installed'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final row = tester.widget<ui.DecorationListItem>(
      find.byKey(const ValueKey('patch-navigation-goldberg')),
    );
    expect(row.onPressed, isNull);
  });

  testWidgets('Goldberg asks for an installed target when none is selected', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    GameEntry? opened;
    const installed = GameEntry(
      appId: 123,
      name: 'Installed game',
      installPath: 'C:/Steam/steamapps/common/Game',
    );
    const uninstalled = GameEntry(appId: 456, name: 'Uninstalled game');
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: GamePatchNavigationPage(
          games: const [installed, uninstalled],
          onOpenDownloads: (_) {},
          onOpenLocalPatches: (_) {},
          onOpenGoldberg: (game) => opened = game,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('patch-navigation-goldberg')));
    await tester.pumpAndSettle();

    expect(find.text('Installed game'), findsOneWidget);
    expect(find.text('Uninstalled game'), findsNothing);
    await tester.tap(find.text('Installed game'));
    await tester.pumpAndSettle();
    expect(opened?.appId, 123);
    expect(tester.takeException(), isNull);
  });
}
