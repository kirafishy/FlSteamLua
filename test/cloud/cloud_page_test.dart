import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:io';

import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:fl_steam_lua/features/library/steam_account_picker.dart';
import 'package:fl_steam_lua/features/steam_protocol/steam_avatar.dart';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_page.dart';
import 'package:fl_steam_lua/features/cloud/cloud_redirect_plugin_page.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/cloud/cloud_storage_page.dart';
import 'package:fl_steam_lua/features/cloud/cloud_steam760_page.dart';
import 'package:fl_steam_lua/features/cloud/cloud_workflows.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/cached_covers.dart';
import 'support/page_cloud_service.dart';
import '../helpers/prism_test_app.dart';

class _AvatarLibrary extends LibraryService {
  _AvatarLibrary({
    required super.paths,
    required super.settings,
    required this.avatar,
  });
  final String avatar;
  int lookups = 0;
  @override
  List<SteamLocalAccount> get accounts => const [
    SteamLocalAccount(
      steamId: '76561197960265851',
      accountName: 'alice',
      personaName: 'Alice',
    ),
    SteamLocalAccount(
      steamId: '76561197960266184',
      accountName: 'bob',
      personaName: 'Bob',
    ),
  ];
  @override
  String? avatarPath(SteamLocalAccount account) {
    lookups++;
    return avatar;
  }
}

class _FilesCloudService extends CloudService {
  _FilesCloudService({required super.paths, required super.settings})
    : super(processReader: () async => []);

  var inspected = 0;
  @override
  List<CloudSave> get saves => const [
    CloudSave(
      appId: 440,
      accountId: '123',
      path: '123/440',
      location: CloudSaveLocation.remote,
      format: CloudSaveFormat.files,
      fileCount: 1,
      size: 3,
    ),
  ];

  @override
  Future<void> refresh({
    int? appId,
    TaskContext? context,
    bool includeRemote = true,
  }) async {}

  @override
  Future<void> refreshIfNeeded({int? appId, TaskContext? context}) =>
      refresh(appId: appId, context: context);

  @override
  Future<List<CloudFileInfo>> inspectSave(
    CloudSave save, {
    TaskContext? context,
  }) async {
    inspected++;
    return const [CloudFileInfo('slot.dat', 3)];
  }
}

void main() {
  testWidgets(
    'plugin file saves use the shared details and management actions',
    (tester) async {
      late Directory directory;
      late SettingsStore settings;
      late _FilesCloudService service;
      await tester.runAsync(() async {
        directory = await Directory.systemTemp.createTemp(
          'cloud-plugin-file-ui-',
        );
        final paths = AppPaths(p.join(directory.path, 'app'));
        await paths.initialize();
        settings = SettingsStore(paths);
        await settings.set('language', 'en');
        await seedCloudCovers(settings, [440]);
        service = _FilesCloudService(paths: paths, settings: settings);
      });
      try {
        await tester.pumpWidget(
          TestApp(
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            theme: appui.buildAppTheme(),
            home: CloudPage(
              service: service,
              game: const GameEntry(appId: 440, name: 'Fixture Game'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('cloud-game-440-123')).last);
        await tester.pumpAndSettle();
        final card = find.byKey(const ValueKey('cloud-save-remote'));
        expect(card, findsOneWidget);
        final labels = tester
            .widget<ui.ContextMenuRegion>(card)
            .menuItems!
            .map((item) => item.label)
            .toList();
        expect(
          labels,
          containsAll([
            'Back up selected save location',
            'Export',
            'Preview deletion',
          ]),
        );
        expect(labels, isNot(contains('Diagnostics')));
        expect(labels, isNot(contains('Pull to plugin cache')));
        expect(labels, isNot(contains('Steam Cloud 760 files')));
        await tester.tap(
          find.descendant(
            of: card,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is ui.GlyphIcon &&
                  widget.glyph == flapp.AppGlyphs.chevronForward,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(CloudFilesSheet), findsOneWidget);
        expect(find.text('slot.dat'), findsOneWidget);
        expect(find.byType(CloudSteam760Page), findsNothing);
        expect(service.inspected, 1);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() async {
          await service.shutdown();
          service.dispose();
          settings.dispose();
          await directory.delete(recursive: true);
        });
      }
    },
  );

  testWidgets(
    'game context limits save list and exposes provider configuration',
    (tester) async {
      late Directory directory;
      late SettingsStore settings;
      late PageCloudService service;
      late _AvatarLibrary library;
      await tester.runAsync(() async {
        directory = await Directory.systemTemp.createTemp('flsteam-cloud-ui-');
        final paths = AppPaths(p.join(directory.path, 'app'));
        await paths.initialize();
        settings = SettingsStore(paths);
        await settings.set('language', 'en');
        await seedCloudCovers(settings, [440, 570]);
        await settings.set('steamPath', p.join(directory.path, 'steam'));
        final avatar = File(p.join(directory.path, 'avatar.png'));
        await File('assets/branding/app.png').copy(avatar.path);
        library = _AvatarLibrary(
          paths: paths,
          settings: settings,
          avatar: avatar.path,
        );
        service = PageCloudService(
          paths: paths,
          settings: settings,
          configDirectory: p.join(directory.path, 'config'),
          processReader: () async => [],
          credentialCodec: CredentialCodec(
            protect: (bytes) => bytes,
            unprotect: (bytes) => bytes,
          ),
        );
        await service.setSyncPath(p.join(directory.path, 'saves'));
        final tf = File(p.join(service.syncPath, '123', '440', 'save.dat'));
        await tf.parent.create(recursive: true);
        await tf.writeAsString('save');
        final other = File(p.join(service.syncPath, '123', '570', 'save.dat'));
        await other.parent.create(recursive: true);
        await other.writeAsString('save');
        final cache = File(
          p.join(
            settings.steamPath,
            'cloud_redirect',
            'storage',
            '123',
            '440',
            'save.dat',
          ),
        );
        await cache.parent.create(recursive: true);
        await cache.writeAsString('cache');
        await service.refresh();
      });

      Future<void> finishRefresh() async {
        for (
          var attempt = 0;
          (service.loading || service.pageLoading) && attempt < 200;
          attempt++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
      }

      try {
        await tester.pumpWidget(
          TestApp(
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: resolveAppLocale(settings.language),
            home: TestPage(
              child: CloudPage(
                service: service,
                library: library,
                game: const GameEntry(appId: 440, name: 'Team Fortress'),
                games: const [
                  GameEntry(appId: 440, name: 'Team Fortress'),
                  GameEntry(appId: 570, name: 'Dota'),
                ],
              ),
            ),
          ),
        );
        await finishRefresh();
        await tester.runAsync(
          () => precacheImage(
            FileImage(File(library.avatar)),
            tester.element(find.byType(CloudPage)),
          ),
        );
        expect(service.loading, isFalse);
        expect(service.lastError, isNull);
        expect(find.textContaining('Team Fortress'), findsWidgets);
        expect(find.text('Dota'), findsNothing);
        expect(find.textContaining('Plugin relay cache'), findsNothing);
        expect(find.byType(ui.SegmentedControl<String>), findsNothing);
        expect(find.textContaining('Storage profile'), findsNothing);
        expect(find.textContaining('Last saved ·'), findsOneWidget);
        final pluginEntry = find.byKey(
          const ValueKey('cloud-plugin-management'),
        );
        expect(tester.widget(pluginEntry), isA<flapp.DashboardIconButton>());
        expect(find.byTooltip('CloudRedirect save plugin'), findsOneWidget);
        expect(find.text('CloudRedirect save plugin'), findsNothing);
        final firstGame = find.byKey(const ValueKey('cloud-game-440-123')).last;
        final firstTop = tester.getTopLeft(firstGame).dy;
        await tester.tap(find.byKey(const ValueKey('cloud-account-filter')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('123'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<SteamAccountSelectorButton>(
                find.byKey(const ValueKey('cloud-account-filter')),
              )
              .selectedId,
          '123',
        );
        expect(find.text('Account ID · 123'), findsNothing);
        expect(tester.getTopLeft(firstGame).dy, firstTop);
        expect(
          tester
              .widget<SteamAvatar>(
                find.byKey(const ValueKey('steam-account-avatar-123')),
              )
              .path,
          library.avatar,
        );
        final lookups = library.lookups;
        await tester.tap(find.byKey(const ValueKey('cloud-account-filter')));
        await tester.pumpAndSettle();
        expect(find.text('Alice'), findsOneWidget);
        expect(find.text('Bob'), findsOneWidget);
        await tester.tap(find.text('Bob'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('steam-account-avatar-456')),
          findsOneWidget,
        );
        expect(library.lookups, lookups);
        await tester.tap(find.byKey(const ValueKey('cloud-account-filter')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Alice'));
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Search'));
        await tester.pump(const Duration(milliseconds: 80));
        expect(find.byType(TextField), findsOneWidget);
        await tester.enterText(find.byType(TextField), 'missing');
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('No matching results'), findsOneWidget);
        await tester.enterText(find.byType(TextField), '440');
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.textContaining('Team Fortress'), findsWidgets);
        await tester.enterText(find.byType(TextField), '');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        await tester.tap(find.byKey(const ValueKey('cloud-game-440-123')).last);
        await tester.pumpAndSettle();
        expect(find.byType(flapp.SideSheetScaffold), findsOneWidget);
        expect(find.text('Repositories'), findsOneWidget);
        expect(find.text('Folder repository'), findsNothing);
        expect(find.text('Local'), findsNothing);
        expect(find.text('Plugin relay cache'), findsWidgets);
        expect(find.textContaining('Storage profile'), findsNothing);
        expect(find.textContaining('Last saved ·'), findsWidgets);
        expect(find.text('View files'), findsWidgets);
        expect(find.text('Export repository copy'), findsNothing);
        final repositoryCard = find.byKey(const ValueKey('cloud-save-folder'));
        expect(
          find.descendant(
            of: repositoryCard,
            matching: find.text('Current core configuration'),
          ),
          findsOneWidget,
        );
        final repositoryActions = tester
            .widget<ui.ContextMenuRegion>(repositoryCard)
            .menuItems!;
        expect(
          repositoryActions.map((item) => item.label),
          containsAll([
            'Open folder',
            'Back up selected save location',
            'Export repository copy',
            'Preview deletion',
          ]),
        );
        Navigator.of(tester.element(find.byType(flapp.SideSheetScaffold)))
            .pop();
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Save backups'));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(flapp.SideSheetScaffold), findsOneWidget);
        expect(find.byType(AlertDialog), findsNothing);
        Navigator.of(tester.element(find.byType(flapp.SideSheetScaffold)))
            .pop();
        await tester.pump(const Duration(milliseconds: 500));

        await tester.runAsync(() async {
          await tester.tap(
            find.byKey(const ValueKey('cloud-plugin-management')),
          );
          await tester.pump();
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await finishRefresh();
        await tester.pumpAndSettle();
        expect(find.byType(CloudRedirectPluginPage), findsOneWidget);
        final parental = find.byKey(const ValueKey('cloud-parental-ignore'));
        await tester.scrollUntilVisible(
          parental,
          180,
          scrollable: find
              .descendant(
                of: find.byType(CloudRedirectPluginPage),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        for (
          var attempt = 0;
          tester.widget<flapp.FormRowSwitch>(parental).onChanged == null &&
              attempt < 200;
          attempt++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(
          tester.widget<flapp.FormRowSwitch>(parental).onChanged,
          isNotNull,
        );
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('cloud-configure')));
        await tester.pumpAndSettle();
        expect(find.byType(CloudStoragePage), findsOneWidget);
        await tester.runAsync(() async {
          await tester.tap(find.byTooltip('Add storage'));
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pumpAndSettle();
        expect(find.text('Configure storage'), findsOneWidget);
        await tester.enterText(
          find.descendant(
            of: find.byKey(const ValueKey('cloud-storage-name')),
            matching: find.byType(TextFormField),
          ),
          'Draft',
        );
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(find.text('Discard unsaved changes?'), findsWidgets);
        await tester.tap(find.text('Discard'));
        await tester.pumpAndSettle();
        expect(find.byType(flapp.FormPage), findsNothing);
      } finally {
        await finishRefresh();
        await waitForCloudCovers(tester);
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() async {
          await service.shutdown();
          service.dispose();
          library.dispose();
          settings.dispose();
        });
        await tester.pump();
        await tester.runAsync(() => directory.delete(recursive: true));
      }
    },
  );
}
