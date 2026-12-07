import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/patching/online_fix_config_sheet.dart';
import 'package:fl_steam_lua/features/patching/patch_language_row.dart';
import 'package:fl_steam_lua/features/patching/patching_service.dart';
import 'package:fl_steam_lua/ui/localization.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temporary;
  late Directory game;
  late SettingsStore settings;
  late PatchingService patching;
  late PatchTarget target;
  const firstText =
      '; retain patch comment\r\n'
      '[Main]\r\n'
      'Language = english\r\n'
      'AccountName=Original\r\n'
      '[Custom]\r\n'
      'FutureOption=untouched\r\n';
  const secondText =
      '# retain second comment\n'
      '[Network]\n'
      'language=custom_original\n'
      'Port=27015\n';
  const booleanText =
      '\uFEFF; retain boolean configuration comment\r\n'
      '[Main]\r\n'
      'Language = english\r\n'
      'BuildId=0\r\n'
      'UnlockAllDLC = FaLsE\r\n'
      '; retain interface comment\r\n'
      '[Interfaces]\r\n'
      'Apps=TRUE\r\n'
      'Revision=1\r\n'
      'FutureOption=true-like\r\n';
  const translatedText =
      '\uFEFF; retain translated configuration comment\r\n'
      '[Main]\r\n'
      'RealAppId=123\r\n'
      'FakeAppId=480\r\n'
      'Language = english\r\n'
      'BuildId=0\r\n'
      'UnlockAllDLC = FaLsE\r\n'
      '[Interfaces]\r\n'
      'Apps=TRUE\r\n'
      '[Custom]\r\n'
      'FutureOption=untouched\r\n';

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp(
      'online-fix-config-sheet-',
    );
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

  Future<PatchConfiguration> install({String primaryText = firstText}) async {
    final result = await patching.executeInstall(
      await patching.prepareFiles(
        target,
        {
          'OnlineFix64.dll': Uint8List.fromList([1, 2, 3]),
          p.join('Client', 'OnlineFix.ini'): Uint8List.fromList(
            utf8.encode(primaryText),
          ),
          p.join('Server', 'OnlineFix.ini'): Uint8List.fromList(
            utf8.encode(secondText),
          ),
        },
        downloadId: 'fixture-online-fix',
        kind: 'fix',
      ),
    );
    return patching.loadOnlineFixConfiguration(target, result.installation.id);
  }

  Future<BuildContext> mount(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    Size size = const Size(1100, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late BuildContext host;
    await tester.pumpWidget(
      MaterialApp(
        theme: ui.buildAppTheme(),
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ui.StatusManager(
          child: Builder(
            builder: (context) {
              host = context;
              return const Scaffold(body: SizedBox.expand());
            },
          ),
        ),
      ),
    );
    return host;
  }

  Finder field(String path, String section, String key) =>
      find.byKey(ValueKey('online-fix-field-$path-$section-$key'));

  Future<void> edit(
    WidgetTester tester,
    String path,
    String section,
    String key,
    String value,
  ) async {
    final input = field(path, section, key);
    await tester.ensureVisible(input);
    await tester.enterText(
      find.descendant(of: input, matching: find.byType(TextFormField)),
      value,
    );
    await tester.pump();
  }

  Future<void> selectFile(WidgetTester tester, String path) async {
    tester
        .widget<ui.FormRowSelect<String>>(
          find.byKey(const ValueKey('online-fix-file')),
        )
        .onChanged!(path);
    await tester.pumpAndSettle();
  }

  Finder languageSwitch() =>
      find.byKey(const ValueKey('online-fix-language-enabled'));

  Future<void> toggleLanguage(WidgetTester tester) async {
    final toggle = languageSwitch();
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
  }

  Finder translationButton() =>
      find.byKey(const ValueKey('online-fix-translate-fields'));

  Future<void> toggleTranslation(WidgetTester tester) async {
    await tester.tap(translationButton());
    await tester.pumpAndSettle();
  }

  Future<void> toggleBoolean(
    WidgetTester tester,
    String path,
    String section,
    String key,
  ) async {
    final toggle = field(path, section, key);
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
  }

  Future<void> chooseLanguage(WidgetTester tester, String value) async {
    final picker = find.byKey(const ValueKey('patch-language-choose'));
    await tester.ensureVisible(picker);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    final menu = find.byType(ui.CommonPopupMenu);
    expect(
      tester
          .widget<ui.CommonPopupMenu>(menu)
          .items
          .map((item) => item.subtitle),
      isNot(contains(null)),
    );
    await tester.tap(find.descendant(of: menu, matching: find.text(value)));
    await tester.pumpAndSettle();
  }

  Future<void> drain(WidgetTester tester, bool Function() completed) async {
    await tester.pump();
    for (var attempt = 0; attempt < 80 && !completed(); attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(completed(), isTrue);
    await tester.pumpAndSettle();
  }

  for (final (locale, labels) in [
    (
      'zh',
      [
        '基本设置',
        '真实 AppID',
        '伪装 AppID',
        '游戏语言',
        '构建 ID',
        '解锁全部 DLC',
        '接口功能',
        '应用',
      ],
    ),
    (
      'en',
      [
        'Main settings',
        'Real AppID',
        'Override AppID',
        'Game language',
        'Build ID',
        'Unlock all DLC',
        'Interfaces',
        'Apps',
      ],
    ),
  ]) {
    testWidgets(
      '$locale field labels translate on demand without changing INI bytes',
      (tester) async {
        final configuration = (await tester.runAsync(
          () => install(primaryText: translatedText),
        ))!;
        final first = configuration.files.keys.singleWhere(
          (path) => p.split(path).first.toLowerCase() == 'client',
        );
        final host = await mount(
          tester,
          locale: Locale(locale),
          size: const Size(1100, 1400),
        );
        final closed = ui.showModalSideSheet<bool>(
          context: host,
          builder: (_) => OnlineFixConfigSheet(
            patching: patching,
            configuration: configuration,
          ),
        );
        await tester.pumpAndSettle();
        await selectFile(tester, first);
        expect(
          tester.widget<ui.SideSheetHeaderButton>(translationButton()).selected,
          isFalse,
        );
        expect(
          tester.getRect(translationButton()).right,
          lessThanOrEqualTo(
            tester.getRect(find.byKey(const ValueKey('online-fix-save'))).left,
          ),
        );
        for (final label in [
          '[Main]',
          'RealAppId',
          'FakeAppId',
          'Language',
          'BuildId',
          'UnlockAllDLC',
          '[Interfaces]',
          'Apps',
        ]) {
          expect(find.text(label), findsOneWidget);
        }
        await toggleTranslation(tester);
        expect(
          tester.widget<ui.SideSheetHeaderButton>(translationButton()).selected,
          isTrue,
        );
        for (final label in labels) {
          expect(find.text(label), findsOneWidget);
        }
        expect(find.text('[Custom]'), findsOneWidget);
        expect(find.text('FutureOption'), findsOneWidget);
        expect(
          tester
              .widget<ui.FormRowTextField>(field(first, 'Main', 'Language'))
              .controller!
              .text,
          'english',
        );
        expect(
          tester
              .widget<ui.CommonSwitch>(field(first, 'Interfaces', 'Apps'))
              .value,
          isTrue,
        );
        await toggleTranslation(tester);
        expect(find.text('[Main]'), findsOneWidget);
        expect(find.text('RealAppId'), findsOneWidget);
        expect(find.text('Language'), findsOneWidget);
        expect(find.text('[Interfaces]'), findsOneWidget);
        await toggleTranslation(tester);
        await tester.runAsync(() async {
          await tester.tap(find.byKey(const ValueKey('online-fix-save')));
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await drain(
          tester,
          () => find.byType(OnlineFixConfigSheet).evaluate().isEmpty,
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
    'translation and file switches retain drafts and save original field keys',
    (tester) async {
      final configuration = (await tester.runAsync(
        () => install(primaryText: translatedText),
      ))!;
      final first = configuration.files.keys.singleWhere(
        (path) => p.split(path).first.toLowerCase() == 'client',
      );
      final second = configuration.files.keys.singleWhere(
        (path) => path != first,
      );
      final host = await mount(
        tester,
        locale: const Locale('zh'),
        size: const Size(1100, 1400),
      );
      final closed = ui.showModalSideSheet<bool>(
        context: host,
        builder: (_) => OnlineFixConfigSheet(
          patching: patching,
          configuration: configuration,
        ),
      );
      await tester.pumpAndSettle();
      await selectFile(tester, first);
      await edit(tester, first, 'Main', 'RealAppId', '456');
      await edit(tester, first, 'Main', 'Language', 'custom_draft');
      await toggleLanguage(tester);
      await toggleBoolean(tester, first, 'Main', 'UnlockAllDLC');
      await toggleBoolean(tester, first, 'Interfaces', 'Apps');
      await toggleTranslation(tester);
      await selectFile(tester, second);
      expect(find.text('[Network]'), findsOneWidget);
      expect(find.text('Port'), findsOneWidget);
      await selectFile(tester, first);
      await toggleTranslation(tester);
      for (final (key, value) in [
        ('RealAppId', '456'),
        ('Language', 'custom_draft'),
      ]) {
        expect(
          tester
              .widget<ui.FormRowTextField>(field(first, 'Main', key))
              .controller!
              .text,
          value,
        );
      }
      expect(tester.widget<ui.CommonSwitch>(languageSwitch()).value, isFalse);
      expect(
        tester
            .widget<ui.CommonSwitch>(field(first, 'Main', 'UnlockAllDLC'))
            .value,
        isTrue,
      );
      expect(
        tester
            .widget<ui.CommonSwitch>(field(first, 'Interfaces', 'Apps'))
            .value,
        isFalse,
      );
      expect(
        await tester.runAsync(
          () => File(p.join(game.path, first)).readAsBytes(),
        ),
        utf8.encode(translatedText),
      );
      await toggleTranslation(tester);
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('online-fix-save')));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await drain(
        tester,
        () => find.byType(OnlineFixConfigSheet).evaluate().isEmpty,
      );
      expect(await closed, isTrue);
      expect(
        await tester.runAsync(
          () => File(p.join(game.path, first)).readAsBytes(),
        ),
        utf8.encode(
          translatedText
              .replaceFirst('RealAppId=123', 'RealAppId=456')
              .replaceFirst('Language = english', '#Language = custom_draft')
              .replaceFirst('UnlockAllDLC = FaLsE', 'UnlockAllDLC = true')
              .replaceFirst('Apps=TRUE', 'Apps=false'),
        ),
      );
      expect(
        await tester.runAsync(
          () => File(p.join(game.path, second)).readAsBytes(),
        ),
        utf8.encode(secondText),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'file fields stay grouped and language drafts survive switching',
    (tester) async {
      final configuration = (await tester.runAsync(install))!;
      final first = configuration.files.keys.singleWhere(
        (path) => p.split(path).first.toLowerCase() == 'client',
      );
      final second = configuration.files.keys.singleWhere(
        (path) => path != first,
      );
      final host = await mount(tester);
      final closed = ui.showModalSideSheet<bool>(
        context: host,
        builder: (_) => OnlineFixConfigSheet(
          patching: patching,
          configuration: configuration,
        ),
      );
      await tester.pumpAndSettle();
      await selectFile(tester, first);
      expect(find.text('[Main]'), findsOneWidget);
      expect(find.text('[Custom]'), findsOneWidget);
      expect(find.text('AccountName'), findsOneWidget);
      expect(find.text('FutureOption'), findsOneWidget);
      expect(find.text('account_steamid'), findsNothing);
      expect(
        find.ancestor(
          of: field(first, 'Main', 'Language'),
          matching: find.byType(PatchLanguageRow),
        ),
        findsOneWidget,
      );
      final selector = tester.widget<ui.FormRowSelect<String>>(
        find.byKey(const ValueKey('online-fix-file')),
      );
      expect(
        selector.options.map((option) => option.$2),
        containsAll([first, second]),
      );
      await edit(tester, first, 'Main', 'Language', 'custom_draft');
      await toggleLanguage(tester);
      expect(tester.widget<ui.CommonSwitch>(languageSwitch()).value, isFalse);
      await selectFile(tester, second);
      expect(languageSwitch(), findsNothing);
      expect(
        tester
            .widget<ui.FormRowTextField>(field(second, 'Network', 'language'))
            .controller!
            .text,
        'custom_original',
      );
      await selectFile(tester, first);
      expect(tester.widget<ui.CommonSwitch>(languageSwitch()).value, isFalse);
      expect(
        tester
            .widget<ui.FormRowTextField>(field(first, 'Main', 'Language'))
            .enabled,
        isFalse,
      );
      expect(
        tester
            .widget<ui.FormRowTextField>(field(first, 'Main', 'Language'))
            .controller!
            .text,
        'custom_draft',
      );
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
    'save updates both INIs while retaining comments and unknown keys',
    (tester) async {
      final configuration = (await tester.runAsync(install))!;
      final first = configuration.files.keys.singleWhere(
        (path) => p.split(path).first.toLowerCase() == 'client',
      );
      final second = configuration.files.keys.singleWhere(
        (path) => path != first,
      );
      final host = await mount(tester);
      final closed = ui.showModalSideSheet<bool>(
        context: host,
        builder: (_) => OnlineFixConfigSheet(
          patching: patching,
          configuration: configuration,
        ),
      );
      await tester.pumpAndSettle();
      await selectFile(tester, first);
      await edit(tester, first, 'Main', 'Language', 'schinese');
      await edit(tester, first, 'Main', 'AccountName', 'Edited nickname');
      await selectFile(tester, second);
      await edit(tester, second, 'Network', 'Port', '27016');
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('online-fix-save')));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await drain(
        tester,
        () => find.byType(OnlineFixConfigSheet).evaluate().isEmpty,
      );
      expect(await closed, isTrue);
      expect(
        await tester.runAsync(
          () => File(p.join(game.path, first)).readAsString(),
        ),
        firstText
            .replaceFirst('Language = english', 'Language = schinese')
            .replaceFirst(
              'AccountName=Original',
              'AccountName=Edited nickname',
            ),
      );
      expect(
        await tester.runAsync(
          () => File(p.join(game.path, second)).readAsString(),
        ),
        secondText.replaceFirst('Port=27015', 'Port=27016'),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('language switch preserves presets across save and reopen', (
    tester,
  ) async {
    var configuration = (await tester.runAsync(
      () => install(
        primaryText: firstText.replaceFirst(
          'Language = english',
          '#Language = english',
        ),
      ),
    ))!;
    final first = configuration.files.keys.singleWhere(
      (path) => p.split(path).first.toLowerCase() == 'client',
    );
    for (final (enabled, preset, expectedValue, expectedLine) in [
      (true, 'schinese', 'schinese', 'Language = schinese'),
      (false, null, 'schinese', '#Language = schinese'),
      (true, null, 'schinese', 'Language = schinese'),
      (false, 'tchinese', 'tchinese', '#Language = tchinese'),
      (true, null, 'tchinese', 'Language = tchinese'),
    ]) {
      final host = await mount(tester);
      final closed = ui.showModalSideSheet<bool>(
        context: host,
        builder: (_) => OnlineFixConfigSheet(
          patching: patching,
          configuration: configuration,
        ),
      );
      await tester.pumpAndSettle();
      await selectFile(tester, first);
      if (preset != null) {
        if (!tester.widget<ui.CommonSwitch>(languageSwitch()).value) {
          await toggleLanguage(tester);
        }
        await chooseLanguage(tester, preset);
      }
      if (tester.widget<ui.CommonSwitch>(languageSwitch()).value != enabled) {
        await toggleLanguage(tester);
      }
      final language = tester.widget<ui.FormRowTextField>(
        field(first, 'Main', 'Language'),
      );
      expect(language.controller!.text, expectedValue);
      expect(language.enabled, enabled);
      expect(
        tester
            .widget<IconButton>(
              find.byKey(const ValueKey('patch-language-choose')),
            )
            .onPressed,
        enabled ? isNotNull : isNull,
      );
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('online-fix-save')));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await drain(
        tester,
        () => find.byType(OnlineFixConfigSheet).evaluate().isEmpty,
      );
      expect(await closed, isTrue);
      expect(
        await tester.runAsync(
          () => File(p.join(game.path, first)).readAsString(),
        ),
        firstText.replaceFirst('Language = english', expectedLine),
      );
      configuration = (await tester.runAsync(
        () => patching.loadOnlineFixConfiguration(
          target,
          configuration.installationId,
        ),
      ))!;
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets(
    'boolean drafts survive file switching and closing leaves files intact',
    (tester) async {
      final configuration = (await tester.runAsync(
        () => install(primaryText: booleanText),
      ))!;
      final first = configuration.files.keys.singleWhere(
        (path) => p.split(path).first.toLowerCase() == 'client',
      );
      final second = configuration.files.keys.singleWhere(
        (path) => path != first,
      );
      final host = await mount(tester);
      final closed = ui.showModalSideSheet<bool>(
        context: host,
        builder: (_) => OnlineFixConfigSheet(
          patching: patching,
          configuration: configuration,
        ),
      );
      await tester.pumpAndSettle();
      await selectFile(tester, first);
      expect(
        tester
            .widget<ui.CommonSwitch>(field(first, 'Main', 'UnlockAllDLC'))
            .value,
        isFalse,
      );
      expect(
        tester
            .widget<ui.CommonSwitch>(field(first, 'Interfaces', 'Apps'))
            .value,
        isTrue,
      );
      for (final (section, key, value) in [
        ('Main', 'BuildId', '0'),
        ('Interfaces', 'Revision', '1'),
        ('Interfaces', 'FutureOption', 'true-like'),
      ]) {
        expect(
          tester
              .widget<ui.FormRowTextField>(field(first, section, key))
              .controller!
              .text,
          value,
        );
      }
      await toggleBoolean(tester, first, 'Main', 'UnlockAllDLC');
      await toggleBoolean(tester, first, 'Interfaces', 'Apps');
      await selectFile(tester, second);
      await selectFile(tester, first);
      expect(
        tester
            .widget<ui.CommonSwitch>(field(first, 'Main', 'UnlockAllDLC'))
            .value,
        isTrue,
      );
      expect(
        tester
            .widget<ui.CommonSwitch>(field(first, 'Interfaces', 'Apps'))
            .value,
        isFalse,
      );
      await tester.tap(find.byKey(const ValueKey('side-sheet-close')));
      await tester.pumpAndSettle();
      expect(await closed, isNull);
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
    'boolean switches save true and false in their original fields and reopen',
    (tester) async {
      var configuration = (await tester.runAsync(
        () => install(primaryText: booleanText),
      ))!;
      final first = configuration.files.keys.singleWhere(
        (path) => p.split(path).first.toLowerCase() == 'client',
      );
      final host = await mount(tester);
      final closed = ui.showModalSideSheet<bool>(
        context: host,
        builder: (_) => OnlineFixConfigSheet(
          patching: patching,
          configuration: configuration,
        ),
      );
      await tester.pumpAndSettle();
      await selectFile(tester, first);
      await toggleBoolean(tester, first, 'Main', 'UnlockAllDLC');
      await toggleBoolean(tester, first, 'Interfaces', 'Apps');
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('online-fix-save')));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await drain(
        tester,
        () => find.byType(OnlineFixConfigSheet).evaluate().isEmpty,
      );
      expect(await closed, isTrue);
      expect(
        await tester.runAsync(
          () => File(p.join(game.path, first)).readAsBytes(),
        ),
        utf8.encode(
          booleanText
              .replaceFirst('UnlockAllDLC = FaLsE', 'UnlockAllDLC = true')
              .replaceFirst('Apps=TRUE', 'Apps=false'),
        ),
      );
      configuration = (await tester.runAsync(
        () => patching.loadOnlineFixConfiguration(
          target,
          configuration.installationId,
        ),
      ))!;
      final reopened = ui.showModalSideSheet<bool>(
        context: host,
        builder: (_) => OnlineFixConfigSheet(
          patching: patching,
          configuration: configuration,
        ),
      );
      await tester.pumpAndSettle();
      await selectFile(tester, first);
      expect(
        tester
            .widget<ui.CommonSwitch>(field(first, 'Main', 'UnlockAllDLC'))
            .value,
        isTrue,
      );
      expect(
        tester
            .widget<ui.CommonSwitch>(field(first, 'Interfaces', 'Apps'))
            .value,
        isFalse,
      );
      await tester.tap(find.byKey(const ValueKey('side-sheet-close')));
      await tester.pumpAndSettle();
      expect(await reopened, isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'commented language stays disabled while unrelated edits preserve it',
    (tester) async {
      final commented = firstText.replaceFirst(
        'Language = english',
        '#Language = english',
      );
      final configuration = (await tester.runAsync(
        () => install(primaryText: commented),
      ))!;
      final first = configuration.files.keys.singleWhere(
        (path) => p.split(path).first.toLowerCase() == 'client',
      );
      final host = await mount(tester);
      final closed = ui.showModalSideSheet<bool>(
        context: host,
        builder: (_) => OnlineFixConfigSheet(
          patching: patching,
          configuration: configuration,
        ),
      );
      await tester.pumpAndSettle();
      await selectFile(tester, first);
      final language = field(first, 'Main', 'Language');
      expect(
        tester.widget<ui.FormRowTextField>(language).controller!.text,
        'english',
      );
      expect(tester.widget<ui.CommonSwitch>(languageSwitch()).value, isFalse);
      expect(tester.widget<ui.FormRowTextField>(language).enabled, isFalse);
      expect(
        tester
            .widget<IconButton>(
              find.byKey(const ValueKey('patch-language-choose')),
            )
            .onPressed,
        isNull,
      );
      await edit(tester, first, 'Main', 'AccountName', 'New name');
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('online-fix-save')));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await drain(
        tester,
        () => find.byType(OnlineFixConfigSheet).evaluate().isEmpty,
      );
      expect(await closed, isTrue);
      expect(
        await tester.runAsync(
          () => File(p.join(game.path, first)).readAsString(),
        ),
        commented.replaceFirst('AccountName=Original', 'AccountName=New name'),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
