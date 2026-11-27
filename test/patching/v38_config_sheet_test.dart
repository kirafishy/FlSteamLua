import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:fl_steam_lua/features/patching/patch_operation_sheet.dart';
import 'package:fl_steam_lua/features/patching/patching_service.dart';
import 'package:fl_steam_lua/features/patching/v38_config.dart';
import 'package:fl_steam_lua/features/patching/v38_config_sheet.dart';
import 'package:fl_steam_lua/ui/localization.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temporary;
  late Directory game;
  late SettingsStore settings;
  late PatchingService patching;
  late PatchTarget target;
  const userText =
      '; keep user comment\r\n'
      '[user::general]\r\n'
      'account_name=Original\r\n'
      'account_steamid=76561198000000001\r\n'
      'language=english\r\n'
      'future_user_key=preserved\r\n';
  const appText =
      '# keep app comment\r\n'
      '[app::dlcs]\r\n'
      'unlock_all=0\r\n'
      'future_app_key=untouched\r\n';
  const account = SteamLocalAccount(
    steamId: '76561198000000002',
    accountName: 'login-name',
    personaName: 'Current nickname',
    mostRecent: true,
  );
  const identity = V38SteamIdentity(
    name: 'Current nickname',
    steamId: '76561198000000002',
  );

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('v38-config-sheet-');
    game = await Directory(p.join(temporary.path, 'game')).create();
    final paths = AppPaths(p.join(temporary.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    patching = PatchingService(paths: paths, settings: settings);
    target = PatchTarget(appId: 123, directory: game.path, gameVersion: '100');
  });

  tearDown(() async {
    settings.dispose();
    await temporary.delete(recursive: true);
  });

  Future<PatchInstallPlan> prepare({String kind = 'v38'}) =>
      patching.prepareFiles(
        target,
        {
          p.join('Binaries', 'steam_settings', 'configs.user.ini'):
              Uint8List.fromList(utf8.encode(userText)),
          p.join('Binaries', 'steam_settings', 'configs.app.ini'):
              Uint8List.fromList(utf8.encode(appText)),
        },
        downloadId: 'fixture-$kind',
        kind: kind,
      );

  Future<V38Configuration> install() async {
    final result = await patching.executeInstall(await prepare());
    return patching.loadV38Configuration(target, result.installation.id);
  }

  Future<BuildContext> mount(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1100, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late BuildContext host;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) {
            host = context;
            return const Scaffold(body: SizedBox.expand());
          },
        ),
      ),
    );
    return host;
  }

  Future<void> drain(WidgetTester tester, bool Function() completed) async {
    await tester.pump();
    for (var attempt = 0; attempt < 80 && !completed(); attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(
      completed(),
      isTrue,
      reason: 'The configuration operation did not finish.',
    );
    await tester.pumpAndSettle();
  }

  Finder field(String path, String section, String key) =>
      find.byKey(ValueKey('v38-field-$path-$section-$key'));

  String fieldValue(
    String path,
    String section,
    String key,
    WidgetTester tester,
  ) => tester
      .widget<ui.FormRowTextField>(field(path, section, key))
      .controller!
      .text;

  Future<void> edit(
    WidgetTester tester,
    String path,
    String section,
    String key,
    String value,
  ) async {
    final widget = field(path, section, key);
    await tester.ensureVisible(widget);
    await tester.enterText(
      find.descendant(of: widget, matching: find.byType(TextFormField)),
      value,
    );
    await tester.pump();
  }

  testWidgets(
    'current account writes immediately without saving unrelated drafts',
    (tester) async {
      final configuration = (await tester.runAsync(install))!;
      final userPath = configuration.files.keys.singleWhere(
        isV38UserConfigurationPath,
      );
      final appPath = configuration.files.keys.singleWhere(
        (path) => !isV38UserConfigurationPath(path),
      );
      final host = await mount(tester);
      final closed = ui.showModalSideSheet<bool>(
        context: host,
        builder: (_) => V38ConfigSheet(
          patching: patching,
          configuration: configuration,
          currentAccountReader: () async => account,
        ),
      );
      await tester.pumpAndSettle();
      await edit(tester, userPath, 'user::general', 'language', 'schinese');
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('v38-use-current-account')));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await drain(
        tester,
        () =>
            tester
                .widget<ui.SideSheetHeaderButton>(
                  find.byKey(const ValueKey('v38-use-current-account')),
                )
                .onPressed !=
            null,
      );
      expect(find.byType(V38ConfigSheet), findsOneWidget);
      expect(
        fieldValue(userPath, 'user::general', 'account_name', tester),
        account.personaName,
      );
      expect(
        fieldValue(userPath, 'user::general', 'account_steamid', tester),
        account.steamId,
      );
      expect(
        fieldValue(userPath, 'user::general', 'language', tester),
        'schinese',
      );
      final persisted = await tester.runAsync(
        () => File(p.join(game.path, userPath)).readAsString(),
      );
      expect(persisted, contains('account_name=${account.personaName}'));
      expect(persisted, contains('account_steamid=${account.steamId}'));
      expect(persisted, contains('language=english'));
      expect(persisted, contains('future_user_key=preserved'));
      expect(
        await tester.runAsync(
          () => File(p.join(game.path, appPath)).readAsString(),
        ),
        appText,
      );
      await tester.tap(find.byKey(const ValueKey('side-sheet-close')));
      await tester.pumpAndSettle();
      expect(await closed, isNull);
      expect(
        await tester.runAsync(
          () => File(p.join(game.path, userPath)).readAsString(),
        ),
        persisted,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'closing ordinary edits leaves both installed INI files unchanged',
    (tester) async {
      final configuration = (await tester.runAsync(install))!;
      final userPath = configuration.files.keys.singleWhere(
        isV38UserConfigurationPath,
      );
      final host = await mount(tester);
      final closed = ui.showModalSideSheet<bool>(
        context: host,
        builder: (_) =>
            V38ConfigSheet(patching: patching, configuration: configuration),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ui.SideSheetHeaderButton>(
              find.byKey(const ValueKey('v38-use-current-account')),
            )
            .onPressed,
        isNull,
      );
      await edit(tester, userPath, 'user::general', 'account_name', 'Unsaved');
      await tester.tap(find.byKey(const ValueKey('side-sheet-close')));
      await tester.pumpAndSettle();
      expect(await closed, isNull);
      for (final file in configuration.files.entries) {
        expect(
          await tester.runAsync(
            () => File(p.join(game.path, file.key)).readAsString(),
          ),
          file.value,
        );
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'saving both configuration files retains comments and unknown fields',
    (tester) async {
      final configuration = (await tester.runAsync(install))!;
      final userPath = configuration.files.keys.singleWhere(
        isV38UserConfigurationPath,
      );
      final appPath = configuration.files.keys.singleWhere(
        (path) => !isV38UserConfigurationPath(path),
      );
      final host = await mount(tester);
      final closed = ui.showModalSideSheet<bool>(
        context: host,
        builder: (_) =>
            V38ConfigSheet(patching: patching, configuration: configuration),
      );
      await tester.pumpAndSettle();
      await edit(
        tester,
        userPath,
        'user::general',
        'account_name',
        'Edited nickname',
      );
      tester
          .widget<ui.FormRowSelect<String>>(
            find.byKey(const ValueKey('v38-file')),
          )
          .onChanged!(appPath);
      await tester.pumpAndSettle();
      await edit(tester, appPath, 'app::dlcs', 'unlock_all', '1');
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('v38-save')));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await drain(tester, () => find.byType(V38ConfigSheet).evaluate().isEmpty);
      expect(await closed, isTrue);
      expect(
        await tester.runAsync(
          () => File(p.join(game.path, userPath)).readAsString(),
        ),
        userText.replaceFirst(
          'account_name=Original',
          'account_name=Edited nickname',
        ),
      );
      expect(
        await tester.runAsync(
          () => File(p.join(game.path, appPath)).readAsString(),
        ),
        appText.replaceFirst('unlock_all=0', 'unlock_all=1'),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'installation account selection is opt-in and cancellation writes nothing',
    (tester) async {
      final plan = (await tester.runAsync(prepare))!;
      final host = await mount(tester);
      final checkbox = find.byKey(const ValueKey('patch-write-steam-account'));
      var result = showPatchInstallSheet(host, plan, steamIdentity: identity);
      await tester.pumpAndSettle();
      expect(tester.widget<ui.CommonCheckBox>(checkbox).value, isFalse);
      expect(tester.widget<ui.CommonCheckBox>(checkbox).onChanged, isNotNull);
      await tester.tap(checkbox);
      await tester.pumpAndSettle();
      expect(tester.widget<ui.CommonCheckBox>(checkbox).value, isTrue);
      await tester.tap(find.byKey(const ValueKey('side-sheet-close')));
      await tester.pumpAndSettle();
      expect(await result, isNull);
      expect(
        await tester.runAsync(() => patching.installedPatches(game.path)),
        isEmpty,
      );

      result = showPatchInstallSheet(host, plan, steamIdentity: identity);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-patch-install')));
      await tester.pumpAndSettle();
      final defaultConfirmation = await result;
      expect(defaultConfirmation, isNotNull);
      expect(defaultConfirmation!.v38Identity, isNull);

      result = showPatchInstallSheet(host, plan, steamIdentity: identity);
      await tester.pumpAndSettle();
      await tester.tap(checkbox);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('confirm-patch-install')));
      await tester.pumpAndSettle();
      expect((await result)!.v38Identity, same(identity));
      expect(
        await tester.runAsync(() => patching.installedPatches(game.path)),
        isEmpty,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'installation disables unavailable accounts and omits the option for other patch types',
    (tester) async {
      final plan = (await tester.runAsync(prepare))!;
      final other = (await tester.runAsync(() => prepare(kind: 'fix')))!;
      final host = await mount(tester);
      final result = showPatchInstallSheet(host, plan);
      await tester.pumpAndSettle();
      final checkbox = tester.widget<ui.CommonCheckBox>(
        find.byKey(const ValueKey('patch-write-steam-account')),
      );
      expect(checkbox.value, isFalse);
      expect(checkbox.onChanged, isNull);
      await tester.tap(find.byKey(const ValueKey('confirm-patch-install')));
      await tester.pumpAndSettle();
      expect((await result)!.v38Identity, isNull);
      final otherResult = showPatchInstallSheet(
        host,
        other,
        steamIdentity: identity,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('patch-write-steam-account')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('side-sheet-close')));
      await tester.pumpAndSettle();
      expect(await otherResult, isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
