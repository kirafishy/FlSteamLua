import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/app/presentation/window_header.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:code_forge/code_forge.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/patching/goldberg_capabilities.dart';
import 'package:fl_steam_lua/features/patching/goldberg_game_info_service.dart';
import 'package:fl_steam_lua/features/patching/goldberg_game_settings.dart';
import 'package:fl_steam_lua/features/patching/goldberg_generation_sheet.dart';
import 'package:fl_steam_lua/features/patching/goldberg_local_context.dart';
import 'package:fl_steam_lua/features/patching/goldberg_settings_page.dart';
import 'package:fl_steam_lua/features/patching/offline_patch_backup.dart';
import 'package:fl_steam_lua/features/patching/patch_ini.dart';
import 'package:fl_steam_lua/features/steam_protocol/steam_protocol_service.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import '../helpers/prism_test_app.dart';

const _diskDlcs = '[app::dlcs]\nunlock_all=0\n441=Disk DLC name\n';
const _draftDlcs = '[app::dlcs]\nunlock_all=0\n441=My unsaved DLC name\n';
const _imagePath = 'achievement_images/generated.png';
const _unusedImagePath = 'achievement_images/replaced-existing.png';
final _imageBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jVmoAAAAASUVORK5CYII=',
);

GoldbergGameInfoResult _generatedInfo() => GoldbergGameInfoResult(
  files: {
    'steam_appid.txt': '440\n',
    'configs.app.ini':
        '[app::dlcs]\nunlock_all=1\n441=Fetched DLC name\n442=New DLC\n',
    'achievements.json': jsonEncode([
      {
        'name': 'EXISTING',
        'displayName': 'Fetched achievement name',
        'description': 'Fetched description',
        'hidden': 0,
        'icon': _unusedImagePath,
        'icongray': '',
      },
      {
        'name': 'GENERATED',
        'displayName': 'Generated achievement',
        'description': 'Generated definition',
        'hidden': 0,
        'icon': _imagePath,
        'icongray': '',
      },
    ]),
    'stats.json': jsonEncode([
      {'name': 'score', 'type': 'int', 'default': '3'},
    ]),
    'controller/InGame.txt': 'Jump=A\n',
  },
  assets: {
    _imagePath: Uint8List.fromList(_imageBytes),
    _unusedImagePath: Uint8List.fromList(_imageBytes),
  },
  parts: const [
    GoldbergInfoPart(
      GoldbergInfoKind.application,
      GoldbergInfoStatus.complete,
      1,
    ),
    GoldbergInfoPart(
      GoldbergInfoKind.dlc,
      GoldbergInfoStatus.partial,
      2,
      issue: GoldbergInfoIssue.sourceUnavailable,
    ),
    GoldbergInfoPart(
      GoldbergInfoKind.achievements,
      GoldbergInfoStatus.complete,
      2,
    ),
    GoldbergInfoPart(
      GoldbergInfoKind.statistics,
      GoldbergInfoStatus.complete,
      1,
    ),
    GoldbergInfoPart(
      GoldbergInfoKind.inventory,
      GoldbergInfoStatus.unavailable,
      0,
      issue: GoldbergInfoIssue.sourceUnavailable,
    ),
    GoldbergInfoPart(
      GoldbergInfoKind.controllers,
      GoldbergInfoStatus.complete,
      1,
    ),
    GoldbergInfoPart(GoldbergInfoKind.images, GoldbergInfoStatus.complete, 2),
  ],
);

class _Generator extends GoldbergGameInfoService {
  _Generator({
    required super.settings,
    required super.steam,
    required http.Client client,
  }) : super(client: client);

  final calls =
      <
        ({
          int appId,
          String language,
          TaskContext? task,
          GoldbergLocalContext? localContext,
        })
      >[];
  Completer<GoldbergGameInfoResult>? gate;

  @override
  Future<GoldbergGameInfoResult> generate(
    int appId, {
    String language = 'english',
    GoldbergLocalContext? localContext,
    TaskContext? task,
  }) async {
    calls.add((
      appId: appId,
      language: language,
      task: task,
      localContext: localContext,
    ));
    // Intentionally allow a late result after cancellation: the real page
    // must check the task before staging anything into its current draft.
    return gate == null ? _generatedInfo() : await gate!.future;
  }
}

class _ObservedSettingsService extends GoldbergGameSettingsService {
  _ObservedSettingsService({
    required super.packageTemplateDirectory,
    required super.backupDirectory,
  });

  final _prepared = <String, GoldbergGameSettings>{};
  final stagedInputs = <GoldbergGameSettings>[];
  final stagedResults = <GoldbergStagedInfo>[];
  final savedProfiles = <GoldbergGameSettings>[];
  Future<GoldbergGameSettings>? saving;

  Future<void> prepare(String directory) async {
    _prepared[p.normalize(directory)] = await super.load(directory);
  }

  @override
  Future<GoldbergGameSettings> load(String gameDirectory) {
    if (_prepared.remove(p.normalize(gameDirectory)) case final profile?) {
      return Future.value(profile);
    }
    return super.load(gameDirectory);
  }

  @override
  GoldbergStagedInfo stageGeneratedInfo(
    GoldbergGameSettings settings, {
    required Map<String, String> files,
    Map<String, List<int>> assets = const {},
    GoldbergCapabilities capabilities = const GoldbergCapabilities.all(),
  }) {
    stagedInputs.add(settings);
    final staged = super.stageGeneratedInfo(
      settings,
      files: files,
      assets: assets,
      capabilities: capabilities,
    );
    stagedResults.add(staged);
    return staged;
  }

  @override
  Future<GoldbergGameSettings> save(
    GoldbergGameSettings settings, {
    Set<String>? dirtyPaths,
    GoldbergCapabilities capabilities = const GoldbergCapabilities.all(),
  }) {
    savedProfiles.add(settings);
    return saving = super.save(
      settings,
      dirtyPaths: dirtyPaths,
      capabilities: capabilities,
    );
  }
}

Finder _key(String value) => find.byKey(ValueKey(value));
Finder _saveButton() => _key('goldberg-manager-save');
Finder _generateButton() => _key('goldberg-generate-info');
Finder _generatingOverlay() => _key('goldberg-generating-overlay');

void _expectGeneratingOverlay(WidgetTester tester) {
  final overlay = _generatingOverlay();
  expect(overlay, findsOneWidget);
  final texts = tester.element(overlay).l10n;
  expect(
    find.descendant(
      of: overlay,
      matching: find.text(texts.goldbergGeneratingInfo),
    ),
    findsOneWidget,
  );
  expect(
    find.descendant(
      of: overlay,
      matching: find.text(texts.goldbergGenerationLeavePageWarning),
    ),
    findsOneWidget,
  );
  expect(
    find.descendant(of: overlay, matching: find.byType(ui.ActivityIndicator)),
    findsOneWidget,
  );
}

Future<void> _chooseCategory(WidgetTester tester, String category) async {
  final target = _key('goldberg-category-$category');
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _chooseFile(WidgetTester tester, String path) async {
  await tester.tap(_key('goldberg-file-choose'));
  await tester.pumpAndSettle();
  final menu = tester.widget<ui.PopupMenu>(find.byType(ui.PopupMenu));
  final item = menu.items.singleWhere((item) => item.subtitle == path);
  final label = find.text(item.label).last;
  await tester.ensureVisible(label);
  await tester.tap(label);
  await tester.pumpAndSettle();
}

Future<flapp.CodeEditorController> _editDlcs(WidgetTester tester) async {
  await _chooseCategory(tester, 'app');
  await _chooseFile(tester, 'configs.app.ini');
  await tester.tap(find.text('Text'));
  await tester.pumpAndSettle();
  final controller = tester
      .widget<flapp.CommonCodeEditor>(find.byType(flapp.CommonCodeEditor))
      .controller;
  controller.text = _draftDlcs;
  await tester.pump();
  return controller;
}

void _unfocusEditor(WidgetTester tester) {
  for (final editor in tester.widgetList<CodeForge>(find.byType(CodeForge))) {
    editor.focusNode?.unfocus();
  }
  FocusManager.instance.primaryFocus?.unfocus();
}

Future<Map<String, List<int>>> _snapshot(Directory directory) async => {
  await for (final entity in directory.list(
    recursive: true,
    followLinks: false,
  ))
    if (entity is File)
      p.posix.joinAll(p.split(p.relative(entity.path, from: directory.path))):
          await entity.readAsBytes(),
};

Future<Map<String, List<int>>> _disk(
  WidgetTester tester,
  Directory directory,
) async => (await tester.runAsync(() => _snapshot(directory)))!;

Future<void> _closeReport(WidgetTester tester) async {
  await tester.tap(_key('side-sheet-close'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  expect(find.byType(GoldbergGenerationSheet), findsNothing);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory fixture;
  late Directory game;
  late Directory selectedLocation;
  late Directory otherLocation;
  late Directory templates;
  late http.Client client;
  late SettingsStore settings;
  late SteamProtocolService steam;
  late _Generator generator;
  late _ObservedSettingsService service;
  late TaskCenter tasks;
  late int backs;

  Future<void> writeSettings(
    Directory location,
    String path,
    String text,
  ) async {
    final file = File(
      p.joinAll([location.path, 'steam_settings', ...p.posix.split(path)]),
    );
    await file.parent.create(recursive: true);
    await file.writeAsString(text, encoding: utf8);
  }

  setUp(() async {
    final parent = Directory(
      p.join(
        Directory.current.path,
        '.temp',
        'offline-native',
        'generation-page-tests',
      ),
    );
    await parent.create(recursive: true);
    fixture = await parent.createTemp('case-');
    game = Directory(p.join(fixture.path, 'game'));
    selectedLocation = Directory(p.join(game.path, 'plugins', 'primary'));
    otherLocation = Directory(p.join(game.path, 'plugins', 'other'));
    templates = Directory(p.join(fixture.path, 'steam_settings.EXAMPLE'));
    await templates.create(recursive: true);
    await writeSettings(
      game,
      'configs.app.ini',
      '[app::dlcs]\n900=Game root\n',
    );
    await writeSettings(
      otherLocation,
      'configs.app.ini',
      '[app::dlcs]\n901=Another DLL\n',
    );
    await writeSettings(selectedLocation, 'steam_appid.txt', '440\n');
    await writeSettings(selectedLocation, 'configs.app.ini', _diskDlcs);
    await writeSettings(
      selectedLocation,
      'configs.main.ini',
      '[main::general]\nsteam_deck=0\n',
    );
    await writeSettings(
      selectedLocation,
      'configs.user.ini',
      '[user::general]\naccount_name=Existing player\n'
          'account_steamid=76561198000000001\nlanguage=schinese\n',
    );
    await writeSettings(
      selectedLocation,
      'achievements.json',
      jsonEncode([
        {
          'name': 'EXISTING',
          'displayName': 'My existing achievement name',
          'description': 'My existing description',
          'hidden': 1,
          'icon': '',
          'icongray': '',
        },
      ]),
    );
    final paths = AppPaths(p.join(fixture.path, 'app'));
    settings = SettingsStore(paths);
    client = MockClient((request) async {
      throw StateError(
        'Unexpected generation-page HTTP request ${request.url}',
      );
    });
    steam = SteamProtocolService(
      paths: paths,
      settings: settings,
      httpClient: client,
    );
    generator = _Generator(settings: settings, steam: steam, client: client);
    service = _ObservedSettingsService(
      packageTemplateDirectory: templates.path,
      backupDirectory: game.path,
    );
    await service.prepare(selectedLocation.path);
    tasks = TaskCenter();
    backs = 0;
  });

  tearDown(() async {
    generator.close();
    steam.dispose();
    settings.dispose();
    client.close();
    tasks.dispose();
    await fixture.delete(recursive: true);
  });

  Future<void> openPage(
    WidgetTester tester, {
    ValueNotifier<bool>? pageActive,
  }) async {
    await tester.runAsync(() => service.prepare(game.path));
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      TestApp(
        theme: appui.buildAppTheme(),
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        builder: (_, child) => flapp.StatusManager(
          topOffset: appui.windowHeaderHeight + ui.pageToolbarHeight,
          child: pageActive == null
              ? child!
              : ValueListenableBuilder<bool>(
                  valueListenable: pageActive,
                  child: child,
                  builder: (_, active, child) =>
                      TickerMode(enabled: active, child: child!),
                ),
        ),
        home: GoldbergGameSettingsPage(
          service: service,
          gameDirectory: game.path,
          gameName: 'Generation fixture',
          gameAppId: 570,
          knownGames: [
            GameEntry(
              appId: 440,
              name: 'Generation fixture',
              installPath: game.path,
              isInstalled: true,
            ),
          ],
          preferredLanguage: 'english',
          steamLanguage: 'japanese',
          configurationLocations: [
            selectedLocation.path,
            game.path,
            otherLocation.path,
          ],
          infoGenerator: generator,
          tasks: tasks,
          backAction: () => backs++,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(_key('goldberg-location-selector'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.text(p.relative(selectedLocation.path, from: game.path)),
    );
    await tester.pumpAndSettle();
    expect(_generateButton(), findsOneWidget);
    expect(find.byType(GoldbergGameSettingsPage), findsOneWidget);
    expect(tester.widget<IconButton>(_saveButton()).onPressed, isNull);
    expect(
      tester.getRect(_generateButton()).bottom,
      lessThanOrEqualTo(ui.pageToolbarHeight),
    );
  }

  testWidgets(
    'partial generation report stages missing definitions and saves only the selected location',
    (tester) async {
      await openPage(tester);
      final controller = await _editDlcs(tester);
      _unfocusEditor(tester);
      await tester.pump();
      final before = await _disk(tester, game);
      final rootBefore = await _disk(
        tester,
        Directory(p.join(game.path, 'steam_settings')),
      );
      final otherBefore = await _disk(tester, otherLocation);

      await tester.tap(_generateButton());
      await tester.pumpAndSettle();
      final sheet = _key('goldberg-generation-sheet');
      expect(sheet, findsOneWidget);
      expect(find.byType(GoldbergGenerationSheet), findsOneWidget);
      final texts = tester.element(sheet).l10n;
      final partial = find.descendant(
        of: sheet,
        matching: find.text(texts.goldbergGeneratePartial),
      );
      expect(partial, findsOneWidget);
      expect(tester.getRect(partial).width, greaterThan(0));
      expect(tester.getRect(partial).overlaps(tester.getRect(sheet)), isTrue);
      expect(
        find.descendant(
          of: sheet,
          matching: find.text(texts.goldbergGenerateComplete),
        ),
        findsNothing,
      );
      for (final (kind, status) in [
        ('dlc', texts.goldbergGenerateStatusPartial),
        ('inventory', texts.goldbergGenerateStatusUnavailable),
        ('controllers', texts.goldbergGenerateStatusComplete),
      ]) {
        final row = _key('goldberg-generation-$kind');
        await tester.ensureVisible(row);
        expect(
          find.descendant(of: row, matching: find.text(status)),
          findsOneWidget,
        );
        expect(tester.widget<ui.DecorationListItem>(row).subtitle, isNull);
      }
      expect(find.text(texts.goldbergGenerateHint), findsNothing);
      expect(find.text(texts.goldbergGenerateUnavailable), findsNothing);
      final info = _key('goldberg-generation-info');
      expect(
        tester.widget<ui.Tooltip>(info).message,
        texts.goldbergGenerateHint,
      );
      await tester.tap(info);
      await tester.pump(const Duration(milliseconds: 250));
      final hint = find.text(texts.goldbergGenerateHint);
      expect(hint, findsOneWidget);
      expect(tester.getRect(hint).width, greaterThan(0));
      RawTooltip.dismissAllToolTips();
      await tester.pumpAndSettle();

      expect(generator.calls, hasLength(1));
      expect(generator.calls.single.appId, 440);
      expect(generator.calls.single.language, 'schinese');
      final localContext = generator.calls.single.localContext!;
      expect(localContext.gameDirectory, selectedLocation.path);
      expect(localContext.applicationDirectory, game.path);
      expect(localContext.games.single.appId, 440);
      expect(localContext.accountName, 'Existing player');
      expect(localContext.steamId, '76561198000000001');
      expect(localContext.language, 'schinese');
      expect(tasks.tasks.single.status, TaskStatus.succeeded);
      expect(service.savedProfiles, isEmpty);
      expect(
        service.stagedInputs.single['configs.app.ini'].rawText,
        _draftDlcs,
      );
      final staged = service.stagedResults.single;
      expect(staged.settings.gameDirectory, selectedLocation.path);
      final dlcs = {
        for (final entry in staged.settings['configs.app.ini'].iniEntries)
          (entry.section, entry.key): entry.value,
      };
      expect(dlcs[('app::dlcs', 'unlock_all')], '0');
      expect(dlcs[('app::dlcs', '441')], 'My unsaved DLC name');
      expect(dlcs[('app::dlcs', '442')], 'New DLC');
      final achievements =
          staged.settings['achievements.json'].jsonValue as List;
      expect(achievements.first, {
        'name': 'EXISTING',
        'displayName': 'My existing achievement name',
        'description': 'My existing description',
        'hidden': 1,
        'icon': '',
        'icongray': '',
      });
      expect(achievements.last, containsPair('name', 'GENERATED'));
      expect(staged.settings.pendingAssets.keys, [_imagePath]);
      expect(staged.settings['configs.app.ini'].isDirty, isTrue);
      expect(staged.settings['achievements.json'].isDirty, isTrue);
      expect(staged.settings['controller/InGame.txt'].isDirty, isTrue);
      expect(await _disk(tester, game), before);

      await _closeReport(tester);
      expect(controller.text, staged.settings['configs.app.ini'].rawText);
      expect(tester.widget<IconButton>(_saveButton()).onPressed, isNotNull);
      expect(service.savedProfiles, isEmpty);
      await tester.runAsync(() async {
        await tester.tap(_saveButton());
        await service.saving!;
      });
      await tester.pumpAndSettle();

      expect(service.savedProfiles.single, same(staged.settings));
      final saved = await _disk(tester, selectedLocation);
      final savedDlcs = {
        for (final entry in readPatchIniEntries(
          utf8.decode(saved['steam_settings/configs.app.ini']!),
        ))
          (entry.section, entry.key): entry.value,
      };
      expect(savedDlcs, dlcs);
      expect(
        utf8.decode(saved['steam_settings/configs.app.ini.bak']!),
        _diskDlcs,
      );
      expect(
        utf8.decode(saved['steam_settings/controller/InGame.txt']!),
        'Jump=A\n',
      );
      expect(saved['steam_settings/$_imagePath'], _imageBytes);
      expect(saved.containsKey('steam_settings/$_unusedImagePath'), isFalse);
      expect(
        (jsonDecode(
          utf8.decode(saved['steam_settings/achievements.json']!),
        ) as List).last,
        containsPair('icon', _imagePath),
      );
      final gameAfter = await _disk(tester, game);
      expect(gameAfter, contains(OfflinePatchBackupStore.manifestName));
      expect(
        await _disk(tester, Directory(p.join(game.path, 'steam_settings'))),
        rootBefore,
      );
      expect(await _disk(tester, otherLocation), otherBefore);
      expect(tester.widget<IconButton>(_saveButton()).onPressed, isNull);
      expect(_generatingOverlay(), findsNothing);
      expect(backs, 0);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'generation overlay remains after closing progress and clears on success',
    (tester) async {
      generator.gate = Completer<GoldbergGameInfoResult>();
      addTearDown(() {
        if (!generator.gate!.isCompleted) {
          generator.gate!.completeError(const TaskCancelled());
        }
      });
      await openPage(tester);
      expect(_generatingOverlay(), findsNothing);
      final currentFile = tester
          .widget<Text>(_key('goldberg-current-file'))
          .data;
      final control = find.byType(ui.Switch).first;
      final originalValue = tester.widget<ui.Switch>(control).value;
      await tester.tap(_generateButton());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await _closeReport(tester);

      _expectGeneratingOverlay(tester);
      final texts = tester.element(_generatingOverlay()).l10n;
      expect(tasks.tasks.single.cancellationRequested, isFalse);
      expect(
        tester
            .getRect(_generatingOverlay())
            .contains(tester.getCenter(_key('goldberg-category-main'))),
        isTrue,
      );
      await tester.tap(control, warnIfMissed: false);
      await tester.tap(_key('goldberg-category-user'), warnIfMissed: false);
      await tester.tap(_key('goldberg-file-choose'), warnIfMissed: false);
      await tester.tap(
        find.text(texts.goldbergManagerTextMode),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(tester.widget<ui.Switch>(control).value, originalValue);
      expect(
        tester.widget<Text>(_key('goldberg-current-file')).data,
        currentFile,
      );
      expect(find.byType(ui.PopupMenu), findsNothing);
      expect(find.byType(flapp.CommonCodeEditor), findsNothing);

      generator.gate!.complete(_generatedInfo());
      await tester.pumpAndSettle();
      expect(_generatingOverlay(), findsNothing);
      expect(tasks.tasks.single.status, TaskStatus.succeeded);
      expect(service.stagedResults, hasLength(1));
      expect(tester.widget<IconButton>(_saveButton()).onPressed, isNotNull);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'generation locks page editing and cancelled late results never stage',
    (tester) async {
      generator.gate = Completer<GoldbergGameInfoResult>();
      await openPage(tester);
      final controller = await _editDlcs(tester);
      controller.selection = const TextSelection.collapsed(
        offset: _draftDlcs.length,
      );
      controller.requestFocus();
      await tester.pump();
      expect(
        tester.widget<CodeForge>(find.byType(CodeForge)).focusNode!.hasFocus,
        isTrue,
      );
      final saveBefore = tester.widget<IconButton>(_saveButton()).onPressed!;
      final before = await _disk(tester, game);

      await tester.tap(_generateButton());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final report = _key('goldberg-generation-sheet');
      expect(report, findsOneWidget);
      expect(generator.calls, hasLength(1));
      final runningTask = tasks.tasks.single;
      final runningFuture = tester
          .widget<GoldbergGenerationSheet>(find.byType(GoldbergGenerationSheet))
          .result;
      expect(tester.widget<IconButton>(_saveButton()).onPressed, isNull);
      expect(
        tester.widget<IconButton>(_key('goldberg-manager-close')).onPressed,
        isNotNull,
      );
      expect(tester.widget<IconButton>(_generateButton()).onPressed, isNotNull);
      expect(
        tester
            .widget<flapp.CommonCodeEditor>(find.byType(flapp.CommonCodeEditor))
            .readOnly,
        isTrue,
      );
      final editorFocus = tester
          .widget<CodeForge>(find.byType(CodeForge))
          .focusNode!;
      expect(editorFocus.hasFocus, isFalse);
      expect(editorFocus.canRequestFocus, isFalse);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      try {
        await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      } finally {
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      }
      saveBefore();
      _unfocusEditor(tester);
      await tester.pump(const Duration(milliseconds: 350));
      expect(generator.calls, hasLength(1));
      expect(service.savedProfiles, isEmpty);
      expect(service.stagedResults, isEmpty);
      expect(backs, 0);
      expect(controller.text, _draftDlcs);
      expect(find.text('Discard unsaved changes?'), findsNothing);

      await _closeReport(tester);
      expect(find.byType(GoldbergGenerationSheet), findsNothing);
      _expectGeneratingOverlay(tester);
      expect(runningTask.cancellationRequested, isFalse);
      final currentFile = tester
          .widget<Text>(_key('goldberg-current-file'))
          .data;
      final texts = tester.element(_generatingOverlay()).l10n;
      await tester.tap(_key('goldberg-category-main'), warnIfMissed: false);
      await tester.tap(_key('goldberg-file-choose'), warnIfMissed: false);
      await tester.tap(
        find.text(texts.goldbergManagerVisualMode),
        warnIfMissed: false,
      );
      await tester.tap(
        find.byType(flapp.CommonCodeEditor),
        warnIfMissed: false,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
      await tester.pump();
      expect(
        tester.widget<Text>(_key('goldberg-current-file')).data,
        currentFile,
      );
      expect(find.byType(ui.PopupMenu), findsNothing);
      expect(find.byType(flapp.CommonCodeEditor), findsOneWidget);
      expect(controller.text, _draftDlcs);
      await tester.tap(_generateButton());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(report, findsOneWidget);
      expect(generator.calls, hasLength(1));
      expect(tasks.tasks.single, same(runningTask));
      expect(
        tester
            .widget<GoldbergGenerationSheet>(
              find.byType(GoldbergGenerationSheet),
            )
            .result,
        same(runningFuture),
      );

      final cancel = _key('goldberg-generation-cancel');
      await tester.tap(cancel);
      await tester.pump();
      expect(tasks.tasks.single.cancellationRequested, isTrue);
      expect(tester.widget<ui.TonalButton>(cancel).onPressed, isNull);
      generator.gate!.complete(_generatedInfo());
      await tester.pumpAndSettle();
      expect(tasks.tasks.single.status, TaskStatus.cancelled);
      expect(_generatingOverlay(), findsNothing);
      expect(
        find.descendant(
          of: report,
          matching: find.text(texts.operationCancelled),
        ),
        findsOneWidget,
      );
      expect(_key('goldberg-generation-inventory'), findsNothing);
      expect(service.stagedInputs, isEmpty);
      expect(service.savedProfiles, isEmpty);
      expect(await _disk(tester, game), before);

      await _closeReport(tester);
      _unfocusEditor(tester);
      await tester.pump();
      expect(controller.text, _draftDlcs);
      expect(tester.widget<IconButton>(_generateButton()).onPressed, isNotNull);
      expect(tester.widget<IconButton>(_saveButton()).onPressed, isNotNull);
      expect(
        tester
            .widget<flapp.CommonCodeEditor>(find.byType(flapp.CommonCodeEditor))
            .readOnly,
        isFalse,
      );
      expect(backs, 0);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'failed generation removes the page overlay and restores editing',
    (tester) async {
      generator.gate = Completer<GoldbergGameInfoResult>();
      await openPage(tester);
      final controller = await _editDlcs(tester);
      _unfocusEditor(tester);
      await tester.pump();
      await tester.tap(_generateButton());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await _closeReport(tester);
      _expectGeneratingOverlay(tester);

      generator.gate!.completeError(StateError('Fixture generation failed'));
      await tester.pumpAndSettle();
      expect(tasks.tasks.single.status, TaskStatus.failed);
      expect(_generatingOverlay(), findsNothing);
      expect(service.stagedResults, isEmpty);
      expect(controller.text, _draftDlcs);
      expect(
        tester
            .widget<flapp.CommonCodeEditor>(find.byType(flapp.CommonCodeEditor))
            .readOnly,
        isFalse,
      );
      expect(tester.widget<IconButton>(_saveButton()).onPressed, isNotNull);
      expect(backs, 0);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'leaving generation cancels only after unsaved changes are discarded',
    (tester) async {
      generator.gate = Completer<GoldbergGameInfoResult>();
      await openPage(tester);
      await _editDlcs(tester);
      _unfocusEditor(tester);
      await tester.pump();
      final before = await _disk(tester, game);
      await tester.tap(_generateButton());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await _closeReport(tester);
      _expectGeneratingOverlay(tester);
      final runningTask = tasks.tasks.single;
      final texts = tester.element(_generatingOverlay()).l10n;

      await tester.tap(_key('goldberg-manager-close'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text(texts.discardUnsavedChanges), findsOneWidget);
      expect(runningTask.cancellationRequested, isFalse);
      await tester.tap(
        find.descendant(
          of: find.byType(ui.AlertDialog),
          matching: find.text(texts.cancel),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(backs, 0);
      expect(runningTask.cancellationRequested, isFalse);
      _expectGeneratingOverlay(tester);

      await tester.tap(_key('goldberg-manager-close'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.text(texts.discardAndContinue));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(backs, 1);
      expect(runningTask.cancellationRequested, isTrue);

      generator.gate!.complete(_generatedInfo());
      await tester.pumpAndSettle();
      expect(runningTask.status, TaskStatus.cancelled);
      expect(_generatingOverlay(), findsNothing);
      expect(service.stagedResults, isEmpty);
      expect(service.savedProfiles, isEmpty);
      expect(await _disk(tester, game), before);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'removing the page cancels generation and ignores a late result',
    (tester) async {
      generator.gate = Completer<GoldbergGameInfoResult>();
      await openPage(tester);
      await tester.tap(_generateButton());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await _closeReport(tester);
      _expectGeneratingOverlay(tester);
      final runningTask = tasks.tasks.single;

      await tester.pumpWidget(const SizedBox.shrink());
      expect(runningTask.cancellationRequested, isTrue);
      generator.gate!.complete(_generatedInfo());
      await tester.pumpAndSettle();
      expect(runningTask.status, TaskStatus.cancelled);
      expect(service.stagedResults, isEmpty);
      expect(service.savedProfiles, isEmpty);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'switching away from the page cancels generation and ignores a late result',
    (tester) async {
      final active = ValueNotifier(true);
      addTearDown(active.dispose);
      generator.gate = Completer<GoldbergGameInfoResult>();
      await openPage(tester, pageActive: active);
      await tester.tap(_generateButton());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await _closeReport(tester);
      _expectGeneratingOverlay(tester);
      final runningTask = tasks.tasks.single;
      expect(runningTask.cancellationRequested, isFalse);

      active.value = false;
      await tester.pump();
      expect(runningTask.cancellationRequested, isTrue);
      generator.gate!.complete(_generatedInfo());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(runningTask.status, TaskStatus.cancelled);
      expect(service.stagedResults, isEmpty);
      expect(service.savedProfiles, isEmpty);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
