import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fl_steam_lua/app/app_services.dart';
import 'package:fl_steam_lua/app/library_page.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:fl_steam_lua/features/network/network_preferences.dart';
import 'package:fl_steam_lua/features/store/store_service.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

class _WarningLibrary extends LibraryService {
  _WarningLibrary(AppPaths paths, SettingsStore settings)
    : super(paths: paths, settings: settings);

  final entries = [
    for (var id = 1; id <= 40; id++)
      GameEntry(
        appId: id,
        name: 'Game ${id.toString().padLeft(2, '0')}',
        luaPath: '$id.lua',
        coverUrl: 'https://example.test/cover.png',
      ),
  ];
  List<String> notices = ['Fixture library warning'];

  @override
  List<GameEntry> get games => entries;
  @override
  List<String> get warnings => notices;

  void clearWarnings() {
    notices = [];
    notifyListeners();
  }
}

class _MetadataNetwork extends NetworkPreferences {
  _MetadataNetwork(super.settings);
  final requested = <int>[];

  @override
  Future<({String name, String coverUrl})> scrapeGame(
    int appId, {
    required StoreService store,
    Future<void>? cancelled,
  }) async {
    requested.add(appId);
    throw const FormatException('Fixture metadata failure');
  }
}

class _WarningServices extends AppServices {
  _WarningServices(super.paths) {
    fixtureLibrary = _WarningLibrary(paths, settings);
    fixtureNetwork = _MetadataNetwork(settings);
  }
  _WarningLibrary? fixtureLibrary;
  _MetadataNetwork? fixtureNetwork;

  @override
  LibraryService get library => fixtureLibrary ?? super.library;
  @override
  NetworkPreferences get network => fixtureNetwork ?? super.network;

  @override
  void dispose() {
    super.library.dispose();
    super.network.dispose();
    super.dispose();
  }
}

void main() {
  testWidgets('inactive page defers notice and leaving clears its timer', (
    tester,
  ) async {
    final active = ValueNotifier(false);
    addTearDown(active.dispose);
    await tester.pumpWidget(
      TestApp(
        home: TestPage(
          child: ValueListenableBuilder<bool>(
            valueListenable: active,
            builder: (context, enabled, child) =>
                TickerMode(enabled: enabled, child: child!),
            child: flapp.ToolbarNotice(
              color: const Color(0xffff0000),
              boundsOf: () => const Rect.fromLTWH(16, 88, 700, 400),
              targetBuilder: (toggle, expanded) => IconButton(
                onPressed: toggle,
                icon: const ui.GlyphIcon(flapp.AppGlyphs.error),
              ),
              noticeBuilder: (_, close) => const Padding(
                padding: EdgeInsets.all(14),
                child: Text('Active page notice'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Active page notice'), findsNothing);
    active.value = true;
    await tester.pumpAndSettle();
    expect(find.text('Active page notice'), findsOneWidget);
    active.value = false;
    await tester.pumpAndSettle();
    expect(find.text('Active page notice'), findsNothing);
    await tester.pump(const Duration(seconds: 7));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final opacity in [false, true]) {
    testWidgets('toolbar notice waits for visible paint opacity=$opacity', (
      tester,
    ) async {
      final visible = ValueNotifier(false);
      addTearDown(visible.dispose);
      await tester.pumpWidget(
        TestApp(
          home: TestPage(
            child: ValueListenableBuilder<bool>(
              valueListenable: visible,
              builder: (context, shown, child) => opacity
                  ? Opacity(opacity: shown ? 1 : 0, child: child)
                  : Offstage(offstage: !shown, child: child),
              child: flapp.ToolbarNotice(
                color: const Color(0xffff0000),
                boundsOf: () => const Rect.fromLTWH(16, 88, 700, 400),
                targetBuilder: (toggle, expanded) => IconButton(
                  onPressed: toggle,
                  icon: const ui.GlyphIcon(flapp.AppGlyphs.error),
                ),
                noticeBuilder: (_, close) => const Padding(
                  padding: EdgeInsets.all(14),
                  child: Text('Visible notice'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 7));
      expect(find.text('Visible notice'), findsNothing);
      visible.value = true;
      await tester.pumpAndSettle();
      expect(find.text('Visible notice'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(find.text('Visible notice'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  late Directory root;
  late _WarningServices services;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('library-warning-');
    services = _WarningServices(AppPaths(root.path));
    await services.paths.initialize();
    await services.settings.set('coverCdn', 'direct');
    await services.settings.set('language', 'en');
    final digest = sha256.convert(
      utf8.encode('https://example.test/cover.png'),
    );
    final cover = File(services.paths.file('cache/covers/network-$digest.img'));
    await cover.parent.create(recursive: true);
    await File('assets/branding/app.png').copy(cover.path);
  });

  tearDown(() async {
    expect(services.tasks.runningCount, 0);
    services.dispose();
    await root.delete(recursive: true);
  });

  Future<void> mount(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      TestApp(
        theme: appui.buildAppTheme(),
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: LibraryPage(
          services: services,
          detailBuilder: (_) => const SizedBox(),
          onSettings: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'warning floats above content and returns into its own toolbar group after six seconds',
    (tester) async {
      await mount(tester);
      final banner = find.byKey(const ValueKey('library-warning-banner'));
      final button = find.byKey(const ValueKey('library-warning-button'));
      final scaffold = tester.widget<flapp.AppScaffold>(
        find.byType(flapp.AppScaffold),
      );
      expect(scaffold.actionGroups!.first, hasLength(1));
      expect(scaffold.actionGroups, hasLength(2));
      expect(banner, findsOneWidget);
      expect(
        ModalRoute.of(tester.element(banner)),
        ModalRoute.of(tester.element(button)),
      );
      expect(find.byType(ui.PopupMenu), findsNothing);
      expect(button.hitTestable(), findsOneWidget);
      final gameTop = tester.getTopLeft(find.text('Game 01'));
      expect(tester.getTopLeft(banner).dy, flapp.pageContentTopInset);
      await tester.pump(const Duration(seconds: 5));
      expect(banner, findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(banner, findsNothing);
      expect(button.hitTestable(), findsOneWidget);
      expect(tester.getTopLeft(find.text('Game 01')), gameTop);
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      final textWidth = tester
          .getSize(find.text('Fixture library warning'))
          .width;
      await tester.pumpAndSettle();
      expect(banner, findsOneWidget);
      expect(
        tester.getSize(find.text('Fixture library warning')).width,
        textWidth,
      );
      expect(tester.getTopLeft(find.text('Game 01')), gameTop);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(banner, findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'warning allows list scrolling and clearing warnings removes its popup',
    (tester) async {
      await mount(tester);
      final scroll = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      await tester.dragFrom(const Offset(550, 600), const Offset(0, -250));
      await tester.pumpAndSettle();
      expect(scroll.position.pixels, greaterThan(0));
      expect(
        find.byKey(const ValueKey('library-warning-banner')),
        findsOneWidget,
      );
      services.fixtureLibrary!.clearWarnings();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('library-warning-banner')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('library-warning-button')),
        findsNothing,
      );
      await tester.pump(const Duration(seconds: 7));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'opening details cancels automatic collapse without closing the dialog',
    (tester) async {
      await mount(tester);
      await tester.tap(find.text('Details'));
      await tester.pumpAndSettle();
      expect(find.byType(ui.AlertDialog), findsOneWidget);
      expect(
        find.byKey(const ValueKey('library-warning-banner')),
        findsNothing,
      );
      await tester.pump(const Duration(seconds: 7));
      expect(find.byType(ui.AlertDialog), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('retry requests only failed game metadata', (tester) async {
    final library = services.fixtureLibrary!;
    library.notices = [];
    library.entries[0] = library.entries[0].copyWith(name: 'App 1');
    await mount(tester);
    expect(services.fixtureNetwork!.requested, [1]);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(services.fixtureNetwork!.requested, [1, 1]);
    expect(library.games.first.name, 'App 1');
    await tester.pumpWidget(const SizedBox());
  });
}
