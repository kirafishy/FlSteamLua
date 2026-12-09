import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/routes.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/patching/game_patch_source.dart';
import 'package:fl_steam_lua/features/patching/patch_library.dart';
import 'package:fl_steam_lua/features/patching/patch_download_store.dart';
import 'package:fl_steam_lua/features/patching/online_fix_config_sheet.dart';
import 'package:fl_steam_lua/features/patching/patching_page.dart';
import 'package:fl_steam_lua/features/patching/patching_service.dart';
import 'package:fl_steam_lua/features/patching/v38_config_sheet.dart';
import 'package:fl_steam_lua/features/tools/online/online_pages.dart';
import 'package:fl_steam_lua/features/tools/online/online_fix_666_service.dart';
import 'package:fl_steam_lua/features/tools/online/online_fix_666_view.dart';
import 'package:fl_steam_lua/features/tools/online/online_services.dart';
import 'package:fl_steam_lua/features/tools/tools_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/recording_library.dart';
import '../helpers/prism_test_app.dart';

class _Catalog extends GamePatchSourceService {
  _Catalog(AppPaths paths) : super(paths: paths);
  final requests = <int, Completer<GamePatchCatalog>>{};
  @override
  Future<GamePatchCatalog> loadCatalog(int appId, {TaskContext? context}) =>
      requests.putIfAbsent(appId, Completer<GamePatchCatalog>.new).future;
}

class _OnlineFix extends OnlineFixService {
  _OnlineFix(AppPaths paths) : super(paths: paths);
  final searched = <String>[];
  @override
  Future<String> searchQueryForGame(int appId) async =>
      appId == 123 ? 'Game A' : 'Game B';
  @override
  Future<List<OnlineFixEntry>> search(String query) async {
    searched.add(query);
    return const [
      OnlineFixEntry(title: 'Fixture fix', url: 'https://example.test/fix'),
    ];
  }

  @override
  Future<OnlineFixDetail> details(String url) async => const OnlineFixDetail(
    entry: OnlineFixEntry(
      title: 'Fixture fix',
      url: 'https://example.test/fix',
    ),
    instructions: 'Fixture instructions',
    directoryUrl: 'https://example.test/files/',
    files: [
      OnlineFixFile(name: 'fix.zip', url: 'https://example.test/files/fix.zip'),
    ],
  );

  @override
  Future<File> download(
    OnlineFixFile file, {
    required String referer,
    TaskContext? task,
    OnlineFixDetail? detail,
    Directory? destinationDirectory,
  }) async {
    final archive = Archive()
      ..addFile(ArchiveFile('steam_api64.dll', 3, [7, 8, 9]))
      ..addFile(ArchiveFile('OnlineFix.ini', 3, [4, 5, 6]));
    return File(p.join(destinationDirectory!.path, 'fix.zip'))
        .writeAsBytes(ZipEncoder(password: 'online-fix.me').encode(archive));
  }

  @override
  Future<OnlineFixFeedPage> feed(OnlineFixFeed feed, {int page = 1}) async =>
      OnlineFixFeedPage(
        entries: const [
          OnlineFixEntry(title: 'Fixture fix', url: 'https://example.test/fix'),
        ],
        page: page,
        pages: 1,
      );
}

class _ImportLibrary extends PatchLibrary {
  _ImportLibrary({
    required super.paths,
    required super.onlineFix,
    required super.catalog,
  });

  final firstImport = Completer<void>();
  final imported = <(String, int?)>[];

  @override
  Future<GamePatchDownloadRecord> importArchive(
    String path, {
    int? appId,
    TaskContext? context,
  }) async {
    imported.add((path, appId));
    if (imported.length == 1) await firstImport.future;
    return super.importArchive(path, appId: appId, context: context);
  }
}

class _OnlineFix666 extends OnlineFix666Service {
  final queries = <String>[];

  @override
  Future<OnlineFixFeedPage> list({String query = '', int page = 1}) async {
    queries.add(query);
    return OnlineFixFeedPage(
      entries: const [
        OnlineFixEntry(
          title: '网盘联机补丁',
          url: 'https://www.onlinefix666.com/1822.html',
        ),
      ],
      page: page,
      pages: 1,
    );
  }

  @override
  Future<OnlineFix666Detail> details(String url) async =>
      const OnlineFix666Detail(
        entry: OnlineFixEntry(
          title: '网盘联机补丁',
          url: 'https://www.onlinefix666.com/1822.html',
        ),
        instructions: '将联机补丁解压到游戏目录。',
        links: [
          OnlineFix666Link(
            label: '百度网盘',
            url: 'https://www.onlinefix666.com/dl/baidu/1822/',
            accessCode: 'abcd',
          ),
        ],
      );
}

void main() {
  late Directory directory;
  late AppPaths paths;
  late SettingsStore settings;
  late ToolsService tools;
  late RecordingLibrary luaLibrary;
  late TaskCenter tasks;
  late OnlineFixService online;
  late _OnlineFix666 online666;
  late PatchLibrary library;
  late PatchingService patching;
  late _Catalog catalog;
  const games = [
    GameEntry(appId: 123, name: 'Game A'),
    GameEntry(appId: 456, name: 'Game B'),
  ];

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('flsteam-patch-page-');
    paths = AppPaths(directory.path);
    await paths.initialize();
    settings = SettingsStore(paths);
    luaLibrary = RecordingLibrary(paths: paths, settings: settings);
    addTearDown(luaLibrary.dispose);
    tools = ToolsService(paths: paths, settings: settings, library: luaLibrary);
    tasks = TaskCenter();
    online = _OnlineFix(paths);
    online666 = _OnlineFix666();
    catalog = _Catalog(paths);
    library = PatchLibrary(
      paths: paths,
      onlineFix: online,
      onlineFix666: online666,
      catalog: catalog,
    );
    patching = PatchingService(paths: paths, settings: settings);
  });

  tearDown(() async {
    library.dispose();
    catalog.close();
    online.dispose();
    online666.close();
    tools.dispose();
    settings.dispose();
    tasks.dispose();
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
  });

  Widget app({required Widget page}) => TestApp(
    locale: const Locale('en'),
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: page,
  );

  GamePatchDownloadPage downloadPage({GameEntry? game}) =>
      GamePatchDownloadPage(
        tasks: tasks,
        tools: tools,
        library: library,
        patching: patching,
        game: game,
        games: games,
      );

  PatchManagerPage managerPage({
    GameEntry? game,
    List<GameEntry>? availableGames,
    ValueChanged<GameEntry>? onVerifyFiles,
  }) => PatchManagerPage(
    paths: paths,
    settings: settings,
    tasks: tasks,
    tools: tools,
    library: library,
    patching: patching,
    game: game,
    games: availableGames ?? games,
    onVerifyFiles: onVerifyFiles ?? (_) {},
  );

  void view(WidgetTester tester, [double width = 1100]) {
    tester.view.physicalSize = Size(width, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> drain(
    WidgetTester tester, {
    bool Function()? ready,
    int attempts = 100,
  }) async {
    await tester.pump();
    final completed =
        ready ??
        () => find.byType(ui.LinearProgressIndicator).evaluate().isEmpty;
    for (var attempt = 0; attempt < attempts && !completed(); attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    expect(
      completed(),
      isTrue,
      reason:
          'The page state did not finish loading. ${tasks.tasks.map((task) => '${task.status}: ${task.message}: ${task.error}').join('; ')}',
    );
  }

  testWidgets('manager imports a dropped batch into the bound game in order', (
    tester,
  ) async {
    view(tester);
    library.dispose();
    final imports = _ImportLibrary(
      paths: paths,
      onlineFix: online,
      catalog: catalog,
    );
    library = imports;
    final files = <File>[];
    await tester.runAsync(() async {
      for (final extension in ['zip', 'rar', '7z']) {
        files.add(
          await File(p.join(directory.path, 'fixture.$extension'))
              .writeAsBytes([1, 2, 3]),
        );
      }
    });
    await tester.pumpWidget(app(page: managerPage(game: games.first)));
    await drain(tester);
    await tester.pumpAndSettle();
    final target = find.byType(DropTarget);
    expect(target, findsOneWidget);
    final point = tester.getCenter(target);
    Future<void> desktopEvent(String method, Object arguments) =>
        tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'desktop_drop',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, arguments),
          ),
          (_) {},
        );
    await desktopEvent('entered', [point.dx, point.dy]);
    await tester.pump();
    expect(find.byType(flapp.FileDropOverlay), findsOneWidget);
    await tester.runAsync(
      () => desktopEvent(
        'performOperation',
        files.map((file) => file.path).toList(),
      ),
    );
    await tester.pump();
    expect(imports.imported, [(files.first.path, 123)]);
    expect(tester.widget<DropTarget>(target).enable, isFalse);
    expect(find.byType(flapp.FileDropOverlay), findsNothing);
    imports.firstImport.complete();
    await drain(
      tester,
      ready: () => tasks.tasks.any((task) => task.status != TaskStatus.running),
    );
    await drain(tester);
    await tester.pumpAndSettle();
    expect(imports.imported, files.map((file) => (file.path, 123)).toList());
    final records = (await tester.runAsync(library.downloads.load))!;
    expect(records, hasLength(3));
    expect(records.every((record) => record.appId == 123), isTrue);
    expect(
      records.every((record) => record.source == PatchSource.local),
      isTrue,
    );
    expect(
      records.map((record) => p.extension(record.archiveRelativePath)),
      unorderedEquals(['.zip', '.rar', '.7z']),
    );
    expect(tasks.tasks.single.status, TaskStatus.succeeded);
    expect(tester.widget<DropTarget>(target).enable, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('source switch stays in content and OnlineFix feeds use appbar', (
    tester,
  ) async {
    view(tester);
    await tester.pumpWidget(app(page: downloadPage()));
    await drain(tester);
    await tester.pumpAndSettle();
    final scaffold = tester.widget<flapp.AppScaffold>(
      find.byType(flapp.AppScaffold),
    );
    expect(scaffold.actions.whereType<SizedBox>(), isEmpty);
    expect(
      find.byType(ui.SegmentedControl<PatchAcquisitionSource>),
      findsOneWidget,
    );
    expect(find.text('Launch patches'), findsOneWidget);
    expect(find.text('Online patches (OnlineFix)'), findsOneWidget);
    expect(
      find.textContaining('Nothing is copied into the game.'),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('patch-onlinefix-recent')), findsNothing);
    tester.view.physicalSize = const Size(700, 850);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Online patches (OnlineFix)'));
    await tester.pumpAndSettle();
    expect(find.byType(OnlineFixView), findsOneWidget);
    expect(find.text('Fixture fix'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('patch-onlinefix-recent')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('patch-onlinefix-popular')),
      findsOneWidget,
    );
    expect(find.byTooltip('Related tools'), findsNothing);
    expect(
      tester
          .widget<flapp.DashboardIconButton>(
            find.byKey(const ValueKey('patch-onlinefix-recent')),
          )
          .selected,
      isTrue,
    );
    await tester.tap(find.byKey(const ValueKey('patch-onlinefix-popular')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<flapp.DashboardIconButton>(
            find.byKey(const ValueKey('patch-onlinefix-popular')),
          )
          .selected,
      isTrue,
    );
    final sources = tester.widget<ui.SegmentedControl<PatchAcquisitionSource>>(
      find.byType(ui.SegmentedControl<PatchAcquisitionSource>),
    );
    final source666 = sources.segments.singleWhere(
      (segment) => segment.$1 == PatchAcquisitionSource.onlineFix666,
    );
    await tester.tap(find.text(source666.$2));
    await tester.pumpAndSettle();
    expect(find.byType(OnlineFix666View), findsOneWidget);
    expect(find.text('网盘联机补丁'), findsOneWidget);
    expect(find.byKey(const ValueKey('patch-onlinefix-recent')), findsNothing);
    expect(find.byKey(const ValueKey('patch-onlinefix-popular')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('OnlineFix666 searches the bound game name without name lookup', (
    tester,
  ) async {
    view(tester);
    await tester.pumpWidget(
      app(
        page: GamePatchDownloadPage(
          tasks: tasks,
          tools: tools,
          library: library,
          patching: patching,
          initialSource: PatchAcquisitionSource.onlineFix666,
          game: const GameEntry(appId: 123, name: '双人成行'),
        ),
      ),
    );
    await drain(tester);
    await tester.pumpAndSettle();
    expect(online666.queries.last, '双人成行');
    expect((online as _OnlineFix).searched, isEmpty);
    expect(find.byType(OnlineFix666View), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('OnlineFix666 opens a cloud drive without download or install', (
    tester,
  ) async {
    view(tester, 700);
    final launches = <MethodCall>[];
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      launches.add(call);
      return true;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await tester.pumpWidget(
      app(
        page: GamePatchDownloadPage(
          tasks: tasks,
          tools: tools,
          library: library,
          patching: patching,
          initialSource: PatchAcquisitionSource.onlineFix666,
        ),
      ),
    );
    await drain(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('网盘联机补丁'));
    await tester.pumpAndSettle();
    expect(find.byType(flapp.SideSheetScaffold), findsOneWidget);
    expect(find.text('Download only'), findsNothing);
    expect(find.text('Download and install'), findsNothing);
    const url = 'https://www.onlinefix666.com/dl/baidu/1822/';
    final link = find.byKey(const ValueKey('online-fix-666-link-$url'));
    await tester.ensureVisible(link);
    await tester.tap(link);
    await tester.pumpAndSettle();
    expect(launches.single.arguments['url'], url);
    expect(launches.single.arguments['useWebView'], isFalse);
    expect(tasks.tasks, isEmpty);
    expect(await tester.runAsync(library.downloads.load), isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('online source searches the selected game automatically', (
    tester,
  ) async {
    view(tester);
    await tester.pumpWidget(app(page: downloadPage(game: games.first)));
    await drain(tester, ready: () => catalog.requests.containsKey(123));
    catalog.requests[123]!.complete(const GamePatchCatalog());
    await drain(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Online patches (OnlineFix)'));
    await tester.pumpAndSettle();
    expect((online as _OnlineFix).searched, ['Game A']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('download only saves the online archive without installation', (
    tester,
  ) async {
    view(tester, 700);
    await tester.pumpWidget(
      app(
        page: GamePatchDownloadPage(
          tasks: tasks,
          tools: tools,
          library: library,
          patching: patching,
          initialSource: PatchAcquisitionSource.onlineFix,
        ),
      ),
    );
    await drain(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fixture fix'));
    await tester.pumpAndSettle();
    expect(find.text('Download only'), findsOneWidget);
    expect(find.text('Download and install'), findsOneWidget);
    final download = find.byKey(
      const ValueKey('online-fix-download-https://example.test/files/fix.zip'),
    );
    await tester.ensureVisible(download);
    await tester.tap(download);
    await drain(
      tester,
      ready: () =>
          tasks.tasks.length == 1 &&
          tasks.tasks.single.status == TaskStatus.succeeded,
    );
    await drain(tester);
    await tester.pumpAndSettle();
    final records = await tester.runAsync(library.downloads.load);
    expect(records, hasLength(1));
    expect(records!.single.appId, isNull);
    expect(
      await tester.runAsync(() => library.archiveFile(records.single).exists()),
      isTrue,
    );
    expect(find.byKey(const ValueKey('confirm-patch-install')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final selectManagerGame in [true, false]) {
    testWidgets(
      'online installation can be uninstalled from the retained manager (selected game: $selectManagerGame)',
      (tester) async {
        view(tester);
        late GameEntry game;
        late File original;
        await tester.runAsync(() async {
          final libraryRoot = Directory(
            p.join(directory.path, 'steam-library'),
          );
          final root = await Directory(
            p.join(libraryRoot.path, 'steamapps', 'common', 'Game'),
          ).create(recursive: true);
          await File(
            p.join(libraryRoot.path, 'steamapps', 'appmanifest_123.acf'),
          ).writeAsString(
            '"AppState" { "appid" "123" "installdir" "Game" "buildid" "100" }',
          );
          original = File(p.join(root.path, 'steam_api64.dll'));
          await original.writeAsBytes([1, 2, 3]);
          game = GameEntry(
            appId: 123,
            name: 'Game A',
            installPath: root.path,
            libraryPath: libraryRoot.path,
          );
        });
        await tester.pumpWidget(
          app(
            page: managerPage(
              game: selectManagerGame ? game : null,
              availableGames: [game],
            ),
          ),
        );
        await drain(tester);
        await tester.pumpAndSettle();
        final navigator = tester.state<NavigatorState>(
          find.byType(Navigator).first,
        );
        unawaited(
          navigator.push<void>(
            appui.buildAppPageRoute<void>(
              context: navigator.context,
              builder: (_) => GamePatchDownloadPage(
                tasks: tasks,
                tools: tools,
                library: library,
                patching: patching,
                game: game,
                games: [game],
                initialSource: PatchAcquisitionSource.onlineFix,
              ),
            ),
          ),
        );
        await drain(
          tester,
          ready: () =>
              find.text('Fixture fix').evaluate().isNotEmpty &&
              find.byType(ui.LinearProgressIndicator).evaluate().isEmpty,
        );
        await tester.pumpAndSettle();
        expect((online as _OnlineFix).searched, ['Game A']);
        await tester.tap(find.text('Fixture fix'));
        await tester.pumpAndSettle();
        final install = find.byKey(
          const ValueKey(
            'online-fix-install-https://example.test/files/fix.zip',
          ),
        );
        await tester.ensureVisible(install);
        await tester.tap(install);
        await drain(
          tester,
          ready: () => find
              .byKey(const ValueKey('confirm-patch-install'))
              .evaluate()
              .isNotEmpty,
        );
        await tester.pumpAndSettle();
        expect(find.text('Install options'), findsNothing);
        expect(await tester.runAsync(original.readAsBytes), [1, 2, 3]);
        final records = await tester.runAsync(library.downloads.load);
        expect(records!.single.appId, game.appId);
        await tester.tap(find.byKey(const ValueKey('confirm-patch-install')));
        await drain(
          tester,
          attempts: 600,
          ready: () =>
              tasks.tasks.length == 2 &&
              tasks.tasks.every((task) => task.status == TaskStatus.succeeded),
        );
        expect(await tester.runAsync(original.readAsBytes), [7, 8, 9]);
        await drain(tester);
        await tester.pumpAndSettle();
        navigator.pop();
        await tester.pump(const Duration(milliseconds: 400));
        await drain(tester);
        await tester.pumpAndSettle();
        final uninstall = find.widgetWithText(ui.TonalButton, 'Uninstall');
        expect(uninstall, findsOneWidget);
        expect(tester.widget<ui.TonalButton>(uninstall).onPressed, isNotNull);
        await tester.ensureVisible(uninstall);
        await tester.tap(uninstall);
        await drain(
          tester,
          ready: () =>
              find.byType(flapp.SideSheetScaffold).evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Uninstall'));
        await drain(
          tester,
          attempts: 600,
          ready: () =>
              tasks.tasks.length == 3 &&
              tasks.tasks.every((task) => task.status == TaskStatus.succeeded),
        );
        await drain(tester);
        await tester.pumpAndSettle();
        expect(await tester.runAsync(original.readAsBytes), [1, 2, 3]);
        expect(find.widgetWithText(ui.TonalButton, 'Uninstall'), findsNothing);
        expect(
          await tester.runAsync(
            () => File(p.join(game.installPath!, 'OnlineFix.ini')).exists(),
          ),
          isFalse,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'local uninstall skips a missing original backup and completes remaining files',
    (tester) async {
      view(tester);
      late GameEntry game;
      late File configuration;
      late File original;
      late File added;
      final verificationRequests = <GameEntry>[];
      const originalConfiguration = '[Main]\nLanguage=english\n';
      const patchedConfiguration = '[Main]\nLanguage=schinese\n';
      await tester.runAsync(() async {
        final libraryRoot = Directory(p.join(directory.path, 'steam-library'));
        final root = await Directory(
          p.join(libraryRoot.path, 'steamapps', 'common', 'Game'),
        ).create(recursive: true);
        await File(
          p.join(libraryRoot.path, 'steamapps', 'appmanifest_123.acf'),
        ).writeAsString(
          '"AppState" { "appid" "123" "installdir" "Game" "buildid" "100" }',
        );
        configuration = File(p.join(root.path, 'OnlineFix.ini'));
        await configuration.writeAsString(originalConfiguration);
        original = File(p.join(root.path, 'steam_api64.dll'));
        await original.writeAsBytes([1, 2, 3]);
        added = File(p.join(root.path, 'patch-added.txt'));
        game = GameEntry(
          appId: 123,
          name: 'Game A',
          installPath: root.path,
          libraryPath: libraryRoot.path,
        );
        final configurationBytes = utf8.encode(patchedConfiguration);
        final archive = Archive()
          ..addFile(
            ArchiveFile(
              'OnlineFix.ini',
              configurationBytes.length,
              configurationBytes,
            ),
          )
          ..addFile(ArchiveFile('steam_api64.dll', 3, [7, 8, 9]))
          ..addFile(ArchiveFile('patch-added.txt', 3, [4, 5, 6]));
        final source = await File(p.join(directory.path, 'local-patch.zip'))
            .writeAsBytes(ZipEncoder().encode(archive));
        final record = await library.importArchive(
          source.path,
          appId: game.appId,
        );
        await patching.executeInstall(
          await patching.prepareArchive(
            await patching.resolveTarget(game),
            library.archiveFile(record).path,
            downloadId: record.resourceId,
            archiveSha256: record.archiveSha256,
            kind: 'fix',
            label: record.name,
          ),
        );
        await File('${configuration.path}.bak').delete();
      });
      await tester.pumpWidget(
        app(
          page: flapp.StatusManager(
            child: managerPage(
              game: game,
              availableGames: [game],
              onVerifyFiles: verificationRequests.add,
            ),
          ),
        ),
      );
      await drain(tester);
      await tester.pumpAndSettle();
      final uninstall = find.widgetWithText(ui.TonalButton, 'Uninstall');
      await tester.ensureVisible(uninstall);
      await tester.tap(uninstall);
      await drain(
        tester,
        ready: () => find.byType(flapp.SideSheetScaffold).evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      final texts = lookupAppLocalizations(const Locale('en'));
      expect(find.text(texts.patchRestoreIncomplete), findsOneWidget);
      expect(find.byType(ui.AlertDialog), findsNothing);
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('Uninstall'));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await drain(
        tester,
        ready: () =>
            tasks.tasks.length == 1 &&
            tasks.tasks.single.status == TaskStatus.succeeded,
        attempts: 400,
      );
      await drain(tester);
      await tester.pumpAndSettle();

      expect(
        await tester.runAsync(configuration.readAsString),
        patchedConfiguration,
      );
      expect(await tester.runAsync(original.readAsBytes), [1, 2, 3]);
      expect(await tester.runAsync(added.exists), isFalse);
      expect(find.widgetWithText(ui.TonalButton, 'Uninstall'), findsNothing);
      expect(find.text(texts.patchRestoreIncomplete), findsOneWidget);
      expect(find.text(texts.validateGameFiles), findsOneWidget);
      expect(find.byType(ui.AlertDialog), findsNothing);
      expect(verificationRequests, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'incomplete uninstall offers Steam verification for the affected game',
    (tester) async {
      view(tester);
      late GameEntry game;
      late File original;
      final verificationRequests = <GameEntry>[];
      await tester.runAsync(() async {
        final libraryRoot = Directory(p.join(directory.path, 'steam-library'));
        final root = await Directory(
          p.join(libraryRoot.path, 'steamapps', 'common', 'Game'),
        ).create(recursive: true);
        await File(
          p.join(libraryRoot.path, 'steamapps', 'appmanifest_123.acf'),
        ).writeAsString(
          '"AppState" { "appid" "123" "installdir" "Game" "buildid" "100" }',
        );
        original = File(p.join(root.path, 'steam_api64.dll'));
        await original.writeAsBytes([1, 2, 3]);
        game = GameEntry(
          appId: 123,
          name: 'Game A',
          installPath: root.path,
          libraryPath: libraryRoot.path,
        );
        await patching.executeInstall(
          await patching.prepareFiles(
            await patching.resolveTarget(game),
            {
              'steam_api64.dll': Uint8List.fromList([7, 8, 9]),
            },
            downloadId: 'fixture-modified-patch',
            kind: 'fix',
            label: 'Modified fixture patch',
          ),
        );
        await original.writeAsBytes([4, 5, 6]);
      });
      await tester.pumpWidget(
        app(
          page: flapp.StatusManager(
            child: managerPage(
              game: game,
              availableGames: [game],
              onVerifyFiles: verificationRequests.add,
            ),
          ),
        ),
      );
      await drain(tester);
      await tester.pumpAndSettle();
      final uninstall = find.widgetWithText(ui.TonalButton, 'Uninstall');
      await tester.ensureVisible(uninstall);
      await tester.tap(uninstall);
      await drain(
        tester,
        ready: () => find.byType(flapp.SideSheetScaffold).evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Uninstall'));
      await drain(
        tester,
        ready: () =>
            tasks.tasks.length == 1 &&
            tasks.tasks.single.status == TaskStatus.succeeded,
      );
      await drain(tester);
      await tester.pumpAndSettle();

      final texts = lookupAppLocalizations(const Locale('en'));
      expect(find.text(texts.patchRestoreIncomplete), findsOneWidget);
      expect(verificationRequests, isEmpty);
      expect(await tester.runAsync(original.readAsBytes), [4, 5, 6]);
      await tester.tap(find.text(texts.validateGameFiles));
      await tester.pumpAndSettle();
      expect(verificationRequests, [game]);
      expect(verificationRequests.single.appId, 123);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('locking patch manifests waits for confirmation', (tester) async {
    view(tester);
    final lua = File('${directory.path}/game.lua');
    await tester.runAsync(
      () => lua.writeAsString('addappid(123)\nsetManifestid(456,"123",0)\n'),
    );
    final game = GameEntry(appId: 123, name: 'Game A', luaPath: lua.path);
    luaLibrary.entries = [game];
    final currentDepots = await tester.runAsync(() => tools.depots(game));
    expect(currentDepots, isNotNull);
    expect(
      currentDepots!.singleWhere((depot) => depot.id == 456).manifestId,
      '123',
    );
    await tester.pumpWidget(app(page: downloadPage(game: game)));
    await drain(tester, ready: () => catalog.requests.containsKey(123));
    catalog.requests[123]!.complete(
      GamePatchCatalog(
        patches: [
          GamePatchOption(
            kind: GamePatchKind.v38,
            url: Uri.parse('https://example.test/patch.zip'),
            manifestIds: const {456: '789', 457: '1000'},
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Lock version'));
    await drain(
      tester,
      ready: () => find.byType(ui.AlertDialog).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.byType(ui.AlertDialog), findsOneWidget);
    expect(
      find.textContaining("This will modify the game's Lua file."),
      findsOneWidget,
    );
    expect(find.textContaining('currently locked to 123'), findsOneWidget);
    expect(find.textContaining('will lock to 789'), findsOneWidget);
    expect(find.textContaining('Not locked'), findsOneWidget);
    expect(
      await tester.runAsync(lua.readAsString),
      'addappid(123)\nsetManifestid(456,"123",0)\n',
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(
      await tester.runAsync(lua.readAsString),
      'addappid(123)\nsetManifestid(456,"123",0)\n',
    );

    await tester.tap(find.text('Lock version'));
    await drain(
      tester,
      ready: () => find.byType(ui.AlertDialog).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(ui.AlertDialog),
        matching: find.text('Lock version'),
      ),
    );
    await drain(tester);
    await tester.pumpAndSettle();
    expect(
      await tester.runAsync(lua.readAsString),
      contains('setManifestid(456,"789",0)'),
    );
    expect(
      await tester.runAsync(lua.readAsString),
      contains('setManifestid(457,"1000",0)'),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('inventory failure does not stop the remote catalog request', (
    tester,
  ) async {
    view(tester);
    await tester.runAsync(
      () => library.downloads.file.writeAsString('{"version":99,"records":[]}'),
    );
    await tester.pumpWidget(app(page: downloadPage(game: games.first)));
    await drain(tester, ready: () => catalog.requests.containsKey(123));
    catalog.requests[123]!.complete(
      GamePatchCatalog(
        patches: [
          GamePatchOption(
            kind: GamePatchKind.v38,
            url: Uri.parse('https://example.test/patch.zip'),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('V38 patch'), findsOneWidget);
    expect(find.textContaining('FormatException'), findsNothing);
    expect(find.text('Patch catalog could not be loaded.'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('manager keeps inventory failure in one retryable local state', (
    tester,
  ) async {
    view(tester);
    await tester.runAsync(
      () => library.downloads.file.writeAsString('{"version":99,"records":[]}'),
    );
    await tester.pumpWidget(app(page: managerPage()));
    await drain(tester);
    await tester.pumpAndSettle();
    expect(find.text('Operation failed'), findsOneWidget);
    expect(find.text('invalid inventory'), findsNothing);
    expect(find.textContaining('FormatException'), findsNothing);
    expect(find.text('Get patches'), findsNothing);
    expect(find.byTooltip('Related tools'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Invalid patch download inventory'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('manager opens configuration only for an installed V38 patch', (
    tester,
  ) async {
    view(tester);
    late GameEntry game;
    late ManagedPatchInstallation v38;
    late ManagedPatchInstallation other;
    await tester.runAsync(() async {
      final libraryRoot = Directory(p.join(directory.path, 'steam-library'));
      final gameDirectory = await Directory(
        p.join(libraryRoot.path, 'steamapps', 'common', 'Game'),
      ).create(recursive: true);
      await File(p.join(libraryRoot.path, 'steamapps', 'appmanifest_123.acf'))
          .writeAsString(
            '"AppState" { "appid" "123" "installdir" "Game" "buildid" "100" }',
          );
      game = GameEntry(
        appId: 123,
        name: 'Game A',
        installPath: gameDirectory.path,
        libraryPath: libraryRoot.path,
      );
      final target = await patching.resolveTarget(game);
      final plan = await patching.prepareFiles(
        target,
        {
          p.join('steam_settings', 'configs.user.ini'): Uint8List.fromList(
            utf8.encode('[user::general]\naccount_name=Fixture\n'),
          ),
          p.join('steam_settings', 'configs.app.ini'): Uint8List.fromList(
            utf8.encode('[app::dlcs]\nunlock_all=0\n'),
          ),
        },
        downloadId: 'fixture-v38',
        kind: 'v38',
        label: 'Fixture V38 installation',
      );
      v38 = (await patching.executeInstall(plan)).installation;
      other = (await patching.executeInstall(
        await patching.prepareFiles(
          target,
          {
            'other-patch.bin': Uint8List.fromList([1, 2, 3]),
          },
          downloadId: 'fixture-fix',
          kind: 'fix',
          label: 'Fixture online installation',
        ),
      )).installation;
      await tester.pumpWidget(app(page: managerPage(game: game)));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await drain(tester);
    await tester.pumpAndSettle();
    expect(find.text('Fixture V38 installation'), findsOneWidget);
    expect(find.text('Fixture online installation'), findsOneWidget);
    final configure = find.byKey(ValueKey('v38-configure-${v38.id}'));
    expect(configure, findsOneWidget);
    expect(find.byKey(ValueKey('v38-configure-${other.id}')), findsNothing);
    expect(tester.widget<ui.TonalButton>(configure).onPressed, isNotNull);
    await tester.ensureVisible(configure);
    await tester.runAsync(() async {
      await tester.tap(configure);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await drain(
      tester,
      ready: () => find.byType(V38ConfigSheet).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.byType(flapp.SideSheetScaffold), findsOneWidget);
    expect(find.byKey(const ValueKey('v38-file')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('v38-use-current-account')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('v38-save')), findsOneWidget);
    final loaded = tester.widget<V38ConfigSheet>(find.byType(V38ConfigSheet));
    expect(loaded.configuration.installationId, v38.id);
    expect(loaded.configuration.files, hasLength(2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'OnlineFix configuration opens for online and local patches with an INI',
    (tester) async {
      view(tester);
      tester.view.physicalSize = const Size(1100, 1300);
      final configPath = p.join('Binaries', 'Win64', 'OnlineFix.ini');
      const source = '[Main]\r\nFakeAppId=480\r\n#Language=english\r\n';
      late GameEntry game;
      late ManagedPatchInstallation configured;
      late ManagedPatchInstallation withoutIni;
      late ManagedPatchInstallation local;
      await tester.runAsync(() async {
        final libraryRoot = Directory(p.join(directory.path, 'fix-library'));
        final gameDirectory = await Directory(
          p.join(libraryRoot.path, 'steamapps', 'common', 'Game'),
        ).create(recursive: true);
        await File(
          p.join(libraryRoot.path, 'steamapps', 'appmanifest_123.acf'),
        ).writeAsString(
          '"AppState" { "appid" "123" "installdir" "Game" "buildid" "100" }',
        );
        game = GameEntry(
          appId: 123,
          name: 'Game A',
          installPath: gameDirectory.path,
          libraryPath: libraryRoot.path,
        );
        final target = await patching.resolveTarget(game);
        Future<ManagedPatchInstallation> install(
          String id,
          String kind,
          String path,
        ) async => (await patching.executeInstall(
          await patching.prepareFiles(
            target,
            {path: Uint8List.fromList(utf8.encode(source))},
            downloadId: id,
            kind: kind,
            label: id,
          ),
        )).installation;
        configured = await install('OnlineFix with INI', 'fix', configPath);
        withoutIni = await install('OnlineFix without INI', 'fix', 'fix.dll');
        local = await install(
          'Local OnlineFix configuration',
          'local',
          p.join('Local', 'OnlineFix.ini'),
        );
        await tester.pumpWidget(app(page: managerPage(game: game)));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await drain(tester);
      await tester.pumpAndSettle();
      final configure = find.byKey(
        ValueKey('online-fix-configure-${configured.id}'),
      );
      expect(configure, findsOneWidget);
      expect(
        find.byKey(ValueKey('online-fix-configure-${withoutIni.id}')),
        findsNothing,
      );
      expect(
        find.byKey(ValueKey('online-fix-configure-${local.id}')),
        findsOneWidget,
      );
      await tester.ensureVisible(configure);
      await tester.runAsync(() async {
        await tester.tap(configure);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await drain(
        tester,
        ready: () => find.byType(OnlineFixConfigSheet).evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      expect(find.byType(flapp.SideSheetScaffold), findsOneWidget);
      expect(find.byKey(const ValueKey('online-fix-save')), findsOneWidget);
      expect(find.byKey(const ValueKey('online-fix-file')), findsOneWidget);
      final sheet = tester.widget<OnlineFixConfigSheet>(
        find.byType(OnlineFixConfigSheet),
      );
      expect(sheet.configuration.installationId, configured.id);
      expect(sheet.configuration.target.appId, game.appId);
      expect(sheet.configuration.files, {configPath: source});
      await tester.tap(find.byKey(const ValueKey('side-sheet-close')));
      await tester.pumpAndSettle();
      final localConfigure = find.byKey(
        ValueKey('online-fix-configure-${local.id}'),
      );
      await tester.ensureVisible(localConfigure);
      await tester.runAsync(() async {
        await tester.tap(localConfigure);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await drain(
        tester,
        ready: () => find.byType(OnlineFixConfigSheet).evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      final localSheet = tester.widget<OnlineFixConfigSheet>(
        find.byType(OnlineFixConfigSheet),
      );
      expect(localSheet.configuration.installationId, local.id);
      expect(localSheet.configuration.files, {
        p.join('Local', 'OnlineFix.ini'): source,
      });
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'installed archive repair applies the confirmed EXE preservation plan',
    (tester) async {
      view(tester);
      tester.view.physicalSize = const Size(1100, 1400);
      late GameEntry game;
      late GamePatchDownloadRecord record;
      late File executable;
      late File libraryFile;
      await tester.runAsync(() async {
        final libraryRoot = Directory(p.join(directory.path, 'repair-library'));
        final gameDirectory = await Directory(
          p.join(libraryRoot.path, 'steamapps', 'common', 'Game'),
        ).create(recursive: true);
        await File(
          p.join(libraryRoot.path, 'steamapps', 'appmanifest_123.acf'),
        ).writeAsString(
          '"AppState" { "appid" "123" "installdir" "Game" "buildid" "100" }',
        );
        executable = File(p.join(gameDirectory.path, 'game.exe'));
        libraryFile = File(p.join(gameDirectory.path, 'api.dll'));
        await executable.writeAsBytes([1, 2, 3]);
        await libraryFile.writeAsBytes([4, 5, 6]);
        final archive = Archive()
          ..addFile(ArchiveFile('game.exe', 4, [11, 12, 13, 14]))
          ..addFile(ArchiveFile('api.dll', 4, [21, 22, 23, 24]));
        final zip = File(p.join(directory.path, 'repair-fixture.zip'));
        await zip.writeAsBytes(ZipEncoder().encode(archive));
        record = await library.importArchive(zip.path, appId: 123);
        game = GameEntry(
          appId: 123,
          name: 'Game A',
          installPath: gameDirectory.path,
          libraryPath: libraryRoot.path,
        );
        final target = await patching.resolveTarget(game);
        await patching.executeInstall(
          await patching.prepareArchive(
            target,
            library.archiveFile(record).path,
            downloadId: record.resourceId,
            archiveSha256: record.archiveSha256,
            kind: record.source.name,
            label: 'Installed fixture',
          ),
        );
        // Simulate Steam verification restoring both original files.
        await executable.writeAsBytes([1, 2, 3]);
        await libraryFile.writeAsBytes([4, 5, 6]);
        await tester.pumpWidget(app(page: managerPage(game: game)));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await drain(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text(record.name));
      await tester.pumpAndSettle();
      final repair = find.byKey(ValueKey('patch-install-${record.id}'));
      expect(repair, findsOneWidget);
      expect(find.text('Repair installation'), findsOneWidget);
      await tester.ensureVisible(repair);
      await tester.runAsync(() async {
        await tester.tap(repair);
      });
      await tester.pumpAndSettle();
      final options = tester.widget<flapp.FormPage>(
        find.byType(flapp.FormPage),
      );
      await tester.runAsync(() async {
        options.onSave();
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await drain(
        tester,
        ready: () => find
            .byKey(const ValueKey('confirm-patch-install'))
            .evaluate()
            .isNotEmpty,
      );
      await tester.pumpAndSettle();

      final choice = find.byKey(
        const ValueKey('patch-executable-select-game.exe'),
      );
      expect(choice, findsOneWidget);
      expect(find.text('api.dll'), findsNothing);
      await tester.ensureVisible(choice);
      await tester.runAsync(() async {
        await tester.tap(choice);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await drain(
        tester,
        ready: () =>
            tester.widget<ui.Checkbox>(choice).value == false &&
            tester.widget<ui.Checkbox>(choice).onChanged != null,
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('confirm-patch-install')));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await drain(
        tester,
        ready: () =>
            tasks.tasks.any((task) => task.status != TaskStatus.running),
      );
      expect(
        tasks.tasks.last.status,
        TaskStatus.succeeded,
        reason: '${tasks.tasks.last.error}',
      );
      await drain(tester);
      await tester.pumpAndSettle();

      expect(await tester.runAsync(executable.readAsBytes), [1, 2, 3]);
      expect(await tester.runAsync(libraryFile.readAsBytes), [21, 22, 23, 24]);
      final nextPlan = (await tester.runAsync(() async {
        return patching.prepareArchive(
          await patching.resolveTarget(game),
          library.archiveFile(record).path,
          downloadId: record.resourceId,
          archiveSha256: record.archiveSha256,
          kind: record.source.name,
        );
      }))!;
      expect(nextPlan.executableFiles.single.preserved, isTrue);
      expect(nextPlan.isNoOp, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('manager keeps package management for an uninstalled game', (
    tester,
  ) async {
    view(tester);
    await tester.runAsync(() async {
      final archive = File('${directory.path}/fixture.zip');
      await archive.writeAsBytes([1, 2, 3]);
      await library.importArchive(archive.path, appId: 123);
      final script = File('${directory.path}/settings.vbs');
      await script.writeAsString('fixture');
      await library.importArchive(script.path);
    });
    await tester.pumpWidget(app(page: managerPage(game: games.first)));
    await drain(tester);
    await tester.pumpAndSettle();
    expect(find.text('Game A · Local patches'), findsOneWidget);
    expect(find.text('fixture.zip'), findsOneWidget);
    expect(find.text('settings.vbs'), findsOneWidget);
    expect(find.text('Configuration scripts'), findsOneWidget);
    expect(find.byTooltip('Import package'), findsOneWidget);
    await tester.tap(find.text('fixture.zip'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'The patch manager cannot install or uninstall files until this game has a local installation directory.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('side-sheet-close')));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(700, 850);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
