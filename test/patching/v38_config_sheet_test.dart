import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/l10n/localization.dart';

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
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/prism_test_app.dart';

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
  const booleanAppText =
      '\uFEFF# preserve boolean formatting\r\n'
      '[app::dlcs]\r\n'
      'unlock_all = 0 \r\n'
      '[app::controller]\r\n'
      'steam_input=1\r\n'
      '[app::cloud_saves]\r\n'
      'enabled=FaLsE\r\n'
      'create_default_dir=1\r\n'
      '[app::general]\r\n'
      'BuildId=0\r\n'
      'AppId=1\r\n'
      '[future::settings]\r\n'
      'future_flag=TRUE\r\n'
      'future_number=0\r\n';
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

  Future<PatchInstallPlan> prepare({
    String kind = 'v38',
    String app = appText,
  }) => patching.prepareFiles(
    target,
    {
      p.join('Binaries', 'steam_settings', 'configs.user.ini'):
          Uint8List.fromList(utf8.encode(userText)),
      p.join('Binaries', 'steam_settings', 'configs.app.ini'):
          Uint8List.fromList(utf8.encode(app)),
    },
    downloadId: 'fixture-$kind',
    kind: kind,
  );

  Future<PatchConfiguration> install({String app = appText}) async {
    final result = await patching.executeInstall(await prepare(app: app));
    return patching.loadV38Configuration(target, result.installation.id);
  }

  Future<BuildContext> mount(
    WidgetTester tester, {
    String locale = 'en',
  }) async {
    tester.view.physicalSize = const Size(1100, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late BuildContext host;
    await tester.pumpWidget(
      TestApp(
        locale: Locale(locale),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) {
            host = context;
            return const TestPage(child: SizedBox.expand());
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

  Future<void> selectFile(WidgetTester tester, String path) async {
    tester
        .widget<flapp.FormRowSelect<String>>(
          find.byKey(const ValueKey('v38-file')),
        )
        .onChanged!(path);
    await tester.pumpAndSettle();
  }

  Future<void> revealField(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      150,
      scrollable: find
          .descendant(
            of: find.byType(V38ConfigSheet),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
  }

  Future<void> toggleBoolean(
    WidgetTester tester,
    String path,
    String section,
    String key,
  ) async {
    final toggle = field(path, section, key);
    await revealField(tester, toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
  }

  String fieldValue(
    String path,
    String section,
    String key,
    WidgetTester tester,
  ) => tester
      .widget<flapp.FormRowTextField>(field(path, section, key))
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
                .widget<flapp.SideSheetHeaderButton>(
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
            .widget<flapp.SideSheetHeaderButton>(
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
          .widget<flapp.FormRowSelect<String>>(
            find.byKey(const ValueKey('v38-file')),
          )
          .onChanged!(appPath);
      await tester.pumpAndSettle();
      await toggleBoolean(tester, appPath, 'app::dlcs', 'unlock_all');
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

  for (final (locale, userLabel, sectionLabel, languageLabel) in [
    ('en', 'Account name', 'User settings', 'Game language'),
    ('zh', '账号名', '用户设置', '游戏语言'),
  ]) {
    testWidgets(
      'field translation follows $locale and never changes saved INI data',
      (tester) async {
        final configuration = (await tester.runAsync(install))!;
        final userPath = configuration.files.keys.singleWhere(
          isV38UserConfigurationPath,
        );
        final host = await mount(tester, locale: locale);
        final closed = ui.showModalSideSheet<bool>(
          context: host,
          builder: (_) =>
              V38ConfigSheet(patching: patching, configuration: configuration),
        );
        await tester.pumpAndSettle();
        final translation = find.byKey(const ValueKey('v38-translate-fields'));
        expect(
          tester.widget<flapp.SideSheetHeaderButton>(translation).selected,
          isFalse,
        );
        expect(find.text('account_name'), findsOneWidget);
        expect(find.text('[user::general]'), findsOneWidget);
        await tester.tap(translation);
        await tester.pumpAndSettle();
        expect(
          tester.widget<flapp.SideSheetHeaderButton>(translation).selected,
          isTrue,
        );
        expect(find.text(userLabel), findsOneWidget);
        expect(find.text(sectionLabel), findsOneWidget);
        expect(find.text(languageLabel), findsOneWidget);
        expect(find.text('future_user_key'), findsOneWidget);
        expect(
          fieldValue(userPath, 'user::general', 'account_name', tester),
          'Original',
        );
        expect(
          tester
              .widget<IconButton>(
                find.byKey(const ValueKey('patch-language-choose')),
              )
              .onPressed,
          isNotNull,
        );
        await tester.tap(translation);
        await tester.pumpAndSettle();
        expect(find.text('account_name'), findsOneWidget);
        expect(find.text('[user::general]'), findsOneWidget);
        await tester.runAsync(() async {
          await tester.tap(find.byKey(const ValueKey('v38-save')));
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await drain(
          tester,
          () => find.byType(V38ConfigSheet).evaluate().isEmpty,
        );
        expect(await closed, isTrue);
        for (final file in configuration.files.entries) {
          expect(
            await tester.runAsync(
              () => File(p.join(game.path, file.key)).readAsBytes(),
            ),
            utf8.encode(file.value),
          );
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'boolean switches preserve encoding and unknown numeric fields on save and reopen',
    (tester) async {
      var configuration = (await tester.runAsync(
        () => install(app: booleanAppText),
      ))!;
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
      await selectFile(tester, appPath);
      for (final (section, key, value) in [
        ('app::dlcs', 'unlock_all', false),
        ('app::controller', 'steam_input', true),
        ('app::cloud_saves', 'enabled', false),
        ('app::cloud_saves', 'create_default_dir', true),
        ('future::settings', 'future_flag', true),
      ]) {
        await revealField(tester, field(appPath, section, key));
        expect(
          tester.widget<ui.Switch>(field(appPath, section, key)).value,
          value,
        );
        await toggleBoolean(tester, appPath, section, key);
      }
      for (final (section, key, value) in [
        ('app::general', 'BuildId', '0'),
        ('app::general', 'AppId', '1'),
        ('future::settings', 'future_number', '0'),
      ]) {
        await revealField(tester, field(appPath, section, key));
        expect(fieldValue(appPath, section, key, tester), value);
      }
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('v38-save')));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await drain(tester, () => find.byType(V38ConfigSheet).evaluate().isEmpty);
      expect(await closed, isTrue);
      expect(
        await tester.runAsync(
          () => File(p.join(game.path, appPath)).readAsBytes(),
        ),
        utf8.encode(
          booleanAppText
              .replaceFirst('unlock_all = 0', 'unlock_all = 1')
              .replaceFirst('steam_input=1', 'steam_input=0')
              .replaceFirst('enabled=FaLsE', 'enabled=true')
              .replaceFirst('create_default_dir=1', 'create_default_dir=0')
              .replaceFirst('future_flag=TRUE', 'future_flag=false'),
        ),
      );
      configuration = (await tester.runAsync(
        () =>
            patching.loadV38Configuration(target, configuration.installationId),
      ))!;
      final reopened = ui.showModalSideSheet<bool>(
        context: host,
        builder: (_) =>
            V38ConfigSheet(patching: patching, configuration: configuration),
      );
      await tester.pumpAndSettle();
      await selectFile(tester, appPath);
      for (final (section, key, value) in [
        ('app::dlcs', 'unlock_all', true),
        ('app::controller', 'steam_input', false),
        ('app::cloud_saves', 'enabled', true),
        ('app::cloud_saves', 'create_default_dir', false),
        ('future::settings', 'future_flag', false),
      ]) {
        await revealField(tester, field(appPath, section, key));
        expect(
          tester.widget<ui.Switch>(field(appPath, section, key)).value,
          value,
        );
      }
      await tester.tap(find.byKey(const ValueKey('side-sheet-close')));
      await tester.pumpAndSettle();
      expect(await reopened, isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'boolean drafts survive file and label switching and revert byte for byte',
    (tester) async {
      final configuration = (await tester.runAsync(
        () => install(app: booleanAppText),
      ))!;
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
      await selectFile(tester, appPath);
      await toggleBoolean(tester, appPath, 'app::dlcs', 'unlock_all');
      await toggleBoolean(tester, appPath, 'app::cloud_saves', 'enabled');
      await selectFile(tester, userPath);
      await tester.tap(find.byKey(const ValueKey('v38-translate-fields')));
      await tester.pumpAndSettle();
      await selectFile(tester, appPath);
      expect(find.text('Unlock all DLC'), findsOneWidget);
      await revealField(tester, field(appPath, 'app::dlcs', 'unlock_all'));
      expect(
        tester
            .widget<ui.Switch>(field(appPath, 'app::dlcs', 'unlock_all'))
            .value,
        isTrue,
      );
      await revealField(tester, field(appPath, 'app::cloud_saves', 'enabled'));
      expect(
        tester
            .widget<ui.Switch>(field(appPath, 'app::cloud_saves', 'enabled'))
            .value,
        isTrue,
      );
      await toggleBoolean(tester, appPath, 'app::dlcs', 'unlock_all');
      await toggleBoolean(tester, appPath, 'app::cloud_saves', 'enabled');
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('v38-save')));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await drain(tester, () => find.byType(V38ConfigSheet).evaluate().isEmpty);
      expect(await closed, isTrue);
      for (final file in configuration.files.entries) {
        expect(
          await tester.runAsync(
            () => File(p.join(game.path, file.key)).readAsBytes(),
          ),
          utf8.encode(file.value),
        );
      }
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
      expect(tester.widget<ui.Checkbox>(checkbox).value, isFalse);
      expect(tester.widget<ui.Checkbox>(checkbox).onChanged, isNotNull);
      await tester.tap(checkbox);
      await tester.pumpAndSettle();
      expect(tester.widget<ui.Checkbox>(checkbox).value, isTrue);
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
      final checkbox = tester.widget<ui.Checkbox>(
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
