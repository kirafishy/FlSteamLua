import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/family_sharing/family_sharing_page.dart';
import 'package:fl_steam_lua/features/kernel/kernel_service.dart';
import 'package:fl_steam_lua/features/library/game_card.dart';
import 'package:fl_steam_lua/l10n/app_localizations.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FamilyKernel extends KernelService {
  _FamilyKernel({required super.paths, required super.settings});

  bool supported = true;
  var value = KernelFamilyShareSettings(appIds: [570, 999]);
  final writes = <KernelFamilyShareSettings>[];

  @override
  bool get supportsFamilySharing => supported;

  @override
  String get installRoot => paths.root;

  @override
  Future<KernelFamilyShareSettings> readFamilyShareSettings() async => value;

  @override
  Future<void> saveFamilyShareSettings(KernelFamilyShareSettings next) async {
    writes.add(next);
    value = next;
    notifyListeners();
  }
}

const _games = [
  GameEntry(appId: 570, name: 'Existing Lua game', luaPath: '570.lua'),
  GameEntry(appId: 620, name: 'Available Lua game', luaPath: '620.lua'),
  GameEntry(appId: 440, name: 'Steam-only game'),
  GameEntry(appId: 480, name: 'Spacewar', luaPath: '480.lua'),
  GameEntry(appId: 0, name: 'Invalid game'),
];

void main() {
  late SettingsStore settings;
  late Directory root;
  late _FamilyKernel kernel;
  late int openedKernel;
  final texts = lookupAppLocalizations(const Locale('en'));

  setUp(() async {
    root = await Directory.systemTemp.createTemp('family-sharing-page-');
    final paths = AppPaths(root.path);
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('coverCdn', 'direct');
    await settings.set('language', 'en');
    for (final game in [
      ..._games,
      const GameEntry(appId: 999, name: ''),
      const GameEntry(appId: 730, name: ''),
    ]) {
      final digest = sha256.convert(utf8.encode(game.imageUrl));
      final cover = File(paths.file('cache/covers/network-$digest.img'));
      await cover.parent.create(recursive: true);
      await File('assets/branding/app.png').copy(cover.path);
    }
    kernel = _FamilyKernel(paths: paths, settings: settings);
    openedKernel = 0;
  });

  tearDown(() async {
    kernel.dispose();
    settings.dispose();
    await root.delete(recursive: true);
  });

  Future<void> mount(WidgetTester tester, {double width = 1100}) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        theme: ui.buildAppTheme(),
        home: FamilySharingPage(
          kernel: kernel,
          games: _games,
          onOpenKernel: () => openedKernel++,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openAdd(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('family-share-add')));
    await tester.pumpAndSettle();
  }

  Future<void> sortBy(WidgetTester tester, String option) async {
    await tester.tap(find.byKey(const ValueKey('family-share-sort')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(option));
    await tester.pumpAndSettle();
  }

  testWidgets('old kernel preserves readable list and disables changes', (
    tester,
  ) async {
    kernel.supported = false;
    await mount(tester, width: 860);
    expect(find.byKey(const ValueKey('family-share-current')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('family-share-candidates')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<ui.CommonScaffold>(find.byType(ui.CommonScaffold))
          .titleWidget,
      isNull,
    );
    expect(find.text('Existing Lua game'), findsNWidgets(2));
    expect(find.byKey(const ValueKey('family-share-game-999')), findsOneWidget);
    expect(
      tester
          .widget<ui.CommonSwitch>(
            find.byKey(const ValueKey('family-share-enabled')),
          )
          .onChanged,
      isNull,
    );
    expect(
      tester
          .widget<ui.DashboardIconButton>(
            find.byKey(const ValueKey('family-share-remove-570')),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<ui.DashboardIconButton>(
            find.byKey(const ValueKey('family-share-add-620')),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(
      find.byKey(const ValueKey('family-share-kernel-required')),
    );
    expect(openedKernel, 1);
    expect(kernel.writes, isEmpty);
    await tester.tap(find.byKey(const ValueKey('family-share-info')));
    await tester.pumpAndSettle();
    expect(find.text(texts.familyShareDescription), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('switch keeps the list and removal closes its row', (
    tester,
  ) async {
    await mount(tester);
    await sortBy(tester, texts.appidAscending);
    await tester.tap(find.byKey(const ValueKey('family-share-enabled')));
    await tester.pumpAndSettle();
    expect(kernel.value.enabled, isTrue);
    expect(kernel.value.appIds, [570, 999]);
    await tester.tap(find.byKey(const ValueKey('family-share-enabled')));
    await tester.pumpAndSettle();
    expect(kernel.value.enabled, isFalse);
    expect(kernel.value.appIds, [570, 999]);
    final originalTop = tester.getTopLeft(
      find.byKey(const ValueKey('family-share-game-999')),
    );
    await tester.tap(find.byKey(const ValueKey('family-share-remove-570')));
    await tester.pumpAndSettle();
    expect(kernel.value.appIds, [999]);
    expect(find.byKey(const ValueKey('family-share-game-570')), findsNothing);
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('family-share-game-999'))).dy,
      lessThan(originalTop.dy),
    );
  });

  testWidgets('both lists show covers and all games can be added directly', (
    tester,
  ) async {
    await mount(tester);
    for (final game in _games) {
      expect(
        find.byKey(ValueKey('family-share-candidate-${game.appId}')),
        findsOneWidget,
      );
    }
    for (final key in ['family-share-game-570', 'family-share-candidate-440']) {
      expect(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(GameCoverImage),
        ),
        findsOneWidget,
      );
    }
    for (final id in [570, 480, 0]) {
      expect(
        tester
            .widget<ui.DashboardIconButton>(
              find.byKey(ValueKey('family-share-add-$id')),
            )
            .onPressed,
        isNull,
      );
    }
    await tester.tap(find.byKey(const ValueKey('family-share-add-440')));
    await tester.pumpAndSettle();
    expect(kernel.value.appIds, [570, 999, 440]);
    expect(find.byKey(const ValueKey('family-share-game-440')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('family-share-candidate-440')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<ui.DashboardIconButton>(
            find.byKey(const ValueKey('family-share-add-440')),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const ValueKey('family-share-add-620')));
    await tester.pumpAndSettle();
    expect(kernel.value.appIds, [570, 999, 440, 620]);
    expect(find.text('Available Lua game'), findsNWidgets(2));
  });

  testWidgets(
    'manual AppID rejects invalid and duplicate entries before saving',
    (tester) async {
      await mount(tester);
      await openAdd(tester);
      for (final invalid in ['0', '480', '16777216', 'abc']) {
        await tester.enterText(find.byType(TextFormField), invalid);
        await tester.tap(find.text(texts.confirm));
        await tester.pumpAndSettle();
        expect(find.text(texts.familyShareInvalidAppId), findsOneWidget);
        expect(kernel.writes, isEmpty);
      }
      await tester.enterText(find.byType(TextFormField), '570');
      await tester.tap(find.text(texts.confirm));
      await tester.pumpAndSettle();
      expect(find.text(texts.familyShareAlreadyAdded), findsOneWidget);
      expect(kernel.writes, isEmpty);
      await tester.enterText(find.byType(TextFormField), '730');
      await tester.tap(find.text(texts.confirm));
      await tester.pumpAndSettle();
      expect(kernel.value.appIds, [570, 999, 730]);
      expect(
        find.byKey(const ValueKey('family-share-game-730')),
        findsOneWidget,
      );
    },
  );

  testWidgets('toolbar search filters both lists by name and AppID', (
    tester,
  ) async {
    await mount(tester);
    await tester.tap(find.byKey(const ValueKey('toolbar-search-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'existing');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('family-share-game-570')), findsOneWidget);
    expect(find.byKey(const ValueKey('family-share-game-999')), findsNothing);
    expect(
      find.byKey(const ValueKey('family-share-candidate-570')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('family-share-candidate-620')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('family-share-candidate-440')),
      findsNothing,
    );
    await tester.enterText(find.byType(TextField), '999');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('family-share-game-570')), findsNothing);
    expect(find.byKey(const ValueKey('family-share-game-999')), findsOneWidget);
    for (final game in _games) {
      expect(
        find.byKey(ValueKey('family-share-candidate-${game.appId}')),
        findsNothing,
      );
    }
    await tester.enterText(find.byType(TextField), 'available');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('family-share-candidate-620')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('family-share-game-570')), findsNothing);
    expect(find.byKey(const ValueKey('family-share-game-999')), findsNothing);
    expect(kernel.writes, isEmpty);
  });

  testWidgets('toolbar AppID descending sort applies to both lists', (
    tester,
  ) async {
    await mount(tester);
    await sortBy(tester, texts.appidDescending);
    for (final (prefix, ids) in [
      ('family-share-game', [999, 570]),
      ('family-share-candidate', [620, 570, 480, 440, 0]),
    ]) {
      final positions = [
        for (final id in ids)
          tester.getTopLeft(find.byKey(ValueKey('$prefix-$id'))).dy,
      ];
      for (var index = 1; index < positions.length; index++) {
        expect(positions[index], greaterThan(positions[index - 1]));
      }
    }
    expect(kernel.writes, isEmpty);
  });
}
