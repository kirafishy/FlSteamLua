import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/features/patching/game_patch_navigation_page.dart';
import 'package:fl_steam_lua/ui/localization.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('patch navigation preserves the selected game for each entry', (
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
          onOpenDownloads: (_) => opened.add('downloads'),
          onOpenLocalPatches: (_) => opened.add('local'),
          onOpenOfflinePatch: (selected) =>
              opened.add('offline:${selected?.appId}'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('patch-navigation-downloads')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('patch-navigation-local')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('patch-navigation-offline')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('patch-navigation-downloads')));
    await tester.tap(find.byKey(const ValueKey('patch-navigation-local')));
    await tester.tap(find.byKey(const ValueKey('patch-navigation-offline')));
    expect(opened, ['downloads', 'local', 'offline:123']);
  });

  testWidgets('offline entry opens without an installed game', (tester) async {
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: GamePatchNavigationPage(
          onOpenDownloads: (_) {},
          onOpenLocalPatches: (_) {},
          onOpenOfflinePatch: (game) {
            expect(game, isNull);
            opened = true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('patch-navigation-offline')));
    expect(opened, isTrue);
  });

  testWidgets('offline entry preserves an uninstalled selected game', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    GameEntry? opened;
    const uninstalled = GameEntry(appId: 456, name: 'Uninstalled game');
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: GamePatchNavigationPage(
          game: uninstalled,
          onOpenDownloads: (_) {},
          onOpenLocalPatches: (_) {},
          onOpenOfflinePatch: (game) => opened = game,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('patch-navigation-offline')));
    await tester.pumpAndSettle();

    expect(find.text('Uninstalled game'), findsNothing);
    expect(opened?.appId, 456);
    expect(tester.takeException(), isNull);
  });
}
