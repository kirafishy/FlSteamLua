import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:fl_steam_lua/features/tools/online/spacewar_setup_sheet.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../helpers/prism_test_app.dart';

class _LanguageLibrary extends LibraryService {
  _LanguageLibrary(AppPaths paths, SettingsStore settings)
    : super(paths: paths, settings: settings);

  String? language = 'english';
  bool running = false;
  Object? readError;
  Object? saveError;
  final actions = <String>[];

  @override
  Future<String?> readSpacewarLanguage() async {
    if (readError != null) throw readError!;
    return language;
  }

  @override
  Future<void> setSpacewarLanguage(String value) async {
    actions.add('save:$value');
    if (saveError != null) throw saveError!;
    language = value;
  }

  @override
  Future<void> install(int appId) async {
    actions.add('install:$appId');
  }

  @override
  Future<bool> isSteamRunning() async => running;

  @override
  Future<void> stopSteam() async {
    actions.add('stop');
    running = false;
  }
}

void main() {
  late Directory temp;
  late SettingsStore settings;
  late _LanguageLibrary library;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('flsl-spacewar-sheet-');
    final paths = AppPaths(p.join(temp.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    library = _LanguageLibrary(paths, settings);
  });

  tearDown(() async {
    library.dispose();
    settings.dispose();
    await temp.delete(recursive: true);
  });

  Future<void> mount(
    WidgetTester tester, {
    Size size = const Size(1200, 1100),
    double textScale = 1,
    bool disableAnimations = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      TestApp(
        theme: appui.buildAppTheme(),
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: disableAnimations,
          ),
          child: flapp.StatusManager(child: child!),
        ),
        home: TestPage(
          child: Center(
            child: SizedBox(
              width: 600,
              child: SpacewarSetupSheet(library: library),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final languageRow = find.byKey(const ValueKey('spacewar-language'));

  Future<void> openLanguages(WidgetTester tester) async {
    await tester.ensureVisible(languageRow);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: languageRow, matching: find.byType(TextButton)).first,
    );
    await tester.pumpAndSettle();
  }

  Future<void> chooseChinese(WidgetTester tester) async {
    await openLanguages(tester);
    await tester.tap(find.text('Simplified Chinese'));
    await tester.pumpAndSettle();
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
  }

  testWidgets('loads current language and saves the selected language', (
    tester,
  ) async {
    await mount(tester);
    expect(find.text('English'), findsOneWidget);
    expect(find.text('-onlinefix'), findsOneWidget);
    expect(find.text('-onlinefix -realappid'), findsOneWidget);

    await chooseChinese(tester);

    expect(library.actions, ['save:schinese']);
    expect(library.language, 'schinese');
    expect(
      find.text('Language saved. Start Steam again to apply it.'),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: languageRow,
        matching: find.text('Simplified Chinese'),
      ),
      findsOneWidget,
    );
    await openLanguages(tester);
    final menu = tester.widget<ui.PopupMenu>(find.byType(ui.PopupMenu));
    expect(
      menu.items
          .singleWhere((item) => item.label == 'Simplified Chinese')
          .checked,
      isTrue,
    );
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets('cancelling the Steam close confirmation keeps the language', (
    tester,
  ) async {
    library.running = true;
    await mount(tester);

    await chooseChinese(tester);
    expect(find.text('Close Steam to continue'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(library.actions, isEmpty);
    expect(library.language, 'english');
    expect(find.text('English'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets('confirmed change stops Steam before saving', (tester) async {
    library.running = true;
    await mount(tester);

    await chooseChinese(tester);
    await tester.tap(find.text('Close and continue'));
    await tester.pumpAndSettle();

    expect(library.actions, ['stop', 'save:schinese']);
    expect(library.language, 'schinese');
    expect(library.running, isFalse);
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets(
    'save failure retains the previous value and allows another try',
    (tester) async {
      library.saveError = const FileSystemException('fixture write denied');
      await mount(tester);

      await chooseChinese(tester);
      expect(library.language, 'english');
      expect(find.text('English'), findsOneWidget);
      expect(find.text('Simplified Chinese'), findsNothing);

      library.saveError = null;
      await chooseChinese(tester);
      expect(library.actions, ['save:schinese', 'save:schinese']);
      expect(library.language, 'schinese');
      expect(tester.takeException(), isNull);
      await unmount(tester);
    },
  );

  testWidgets('missing Spacewar manifest leaves language selection disabled', (
    tester,
  ) async {
    library.language = null;
    await mount(tester);

    expect(
      find.text('Install Spacewar to change the multiplayer language.'),
      findsOneWidget,
    );
    await tester.ensureVisible(languageRow);
    await tester.tap(languageRow);
    await tester.pumpAndSettle();
    expect(find.byType(ui.PopupMenu), findsNothing);
    expect(library.actions, isEmpty);
    final buttons = tester.widgetList<TextButton>(
      find.descendant(of: languageRow, matching: find.byType(TextButton)),
    );
    expect(buttons.every((button) => button.onPressed == null), isTrue);
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets('a failed language read can be retried', (tester) async {
    library.readError = const FileSystemException('fixture read denied');
    await mount(tester);
    expect(find.text('Retry'), findsOneWidget);

    library.readError = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.text('English'), findsOneWidget);
    expect(library.actions, isEmpty);
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets('missing Spacewar can be installed from the setup sheet', (
    tester,
  ) async {
    library.language = null;
    library.running = true;
    await mount(tester);

    final installRow = find.byKey(const ValueKey('spacewar-install'));
    expect(find.text('Install Spacewar'), findsOneWidget);
    await tester.ensureVisible(installRow);
    await tester.tap(installRow);
    await tester.pumpAndSettle();

    expect(library.actions, ['install:480']);
    expect(library.language, isNull);
    expect(library.running, isTrue);
    expect(
      find.text('Install Spacewar to change the multiplayer language.'),
      findsOneWidget,
    );
    await tester.ensureVisible(languageRow);
    await tester.tap(languageRow);
    await tester.pumpAndSettle();
    expect(find.byType(ui.PopupMenu), findsNothing);
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets('language selection stays usable in a narrow enlarged window', (
    tester,
  ) async {
    await mount(tester, size: const Size(760, 560), textScale: 1.5);
    await tester.scrollUntilVisible(
      languageRow,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    await chooseChinese(tester);
    expect(library.language, 'schinese');
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets('language selection works with reduced animations', (
    tester,
  ) async {
    await mount(tester, disableAnimations: true);

    await chooseChinese(tester);

    expect(library.actions, ['save:schinese']);
    expect(library.language, 'schinese');
    expect(
      find.descendant(
        of: languageRow,
        matching: find.text('Simplified Chinese'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });
}
