import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:io';
import 'dart:typed_data';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:fl_steam_lua/features/patching/clear_game_tickets.dart';
import 'package:fl_steam_lua/features/patching/ticket_authorization.dart';
import 'package:fl_steam_lua/features/patching/ticket_page.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'ticket_transaction_test.dart'
    show FixtureTicketRegistry, base64EncodeString, base64DecodeString;
import '../helpers/prism_test_app.dart';

class _Library extends LibraryService {
  _Library({
    required super.paths,
    required super.settings,
    required this.luaRoot,
  });

  final String luaRoot;
  bool running = false;
  int stopCount = 0;

  @override
  List<GameEntry> get games => const [
    GameEntry(appId: 480, name: 'Fixture game'),
  ];

  @override
  Future<List<String>> fileRecoveryRoots(String fileName) async => [luaRoot];

  @override
  Future<void> refreshLuaApps(Iterable<int> appIds) async {}

  @override
  Future<bool> isSteamRunning() async => running;

  @override
  Future<void> stopSteam() async {
    stopCount++;
    running = false;
  }
}

class _Feedback extends flapp.StatusManager {
  const _Feedback({required super.child, required this.onAction});

  final ValueChanged<flapp.MessageActionState?> onAction;

  @override
  flapp.StatusManagerState createState() => _FeedbackState();
}

class _FeedbackState extends flapp.StatusManagerState {
  @override
  void message(
    String text, {
    flapp.MessageLevel level = flapp.MessageLevel.info,
    flapp.MessageActionState? actionState,
  }) {
    (widget as _Feedback).onAction(actionState);
  }
}

void main() {
  late Directory temp;
  late AppPaths paths;
  late SettingsStore settings;
  late _Library library;
  late TicketAuthorizationStore store;
  late FixtureTicketRegistry registry;
  late TaskCenter tasks;
  Future<void>? operation;
  Object? failure;
  flapp.MessageActionState? recovery;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('clear-game-tickets-');
    paths = AppPaths(p.join(temp.path, 'app'));
    settings = SettingsStore(paths);
    registry = FixtureTicketRegistry()
      ..steamId = '111'
      ..values['AppTicket'] = Uint8List.fromList([1, 2, 3]);
    tasks = TaskCenter();
    library = _Library(
      paths: paths,
      settings: settings,
      luaRoot: p.join(temp.path, 'lua'),
    );
    store = TicketAuthorizationStore(
      paths: paths,
      library: library,
      registry: registry,
      protect: base64EncodeString,
      unprotect: base64DecodeString,
    );
    operation = null;
    failure = null;
    recovery = null;
  });

  tearDown(() async {
    tasks.dispose();
    library.dispose();
    settings.dispose();
    await temp.delete(recursive: true);
  });

  Future<void> mount(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1100, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      TestApp(
        theme: appui.buildAppTheme(),
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        builder: (context, child) =>
            _Feedback(onAction: (action) => recovery = action, child: child!),
        home: TestPage(
          child: Builder(
            builder: (context) => TextButton(
              key: const ValueKey('clear-game'),
              onPressed: () {
                operation =
                    clearGameTickets(
                      context,
                      game: library.games.single,
                      library: library,
                      store: store,
                      tasks: tasks,
                    ).catchError((Object error) {
                      failure = error;
                    });
              },
              child: const Text('Clear'),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> waitIo(WidgetTester tester) async {
    for (var attempt = 0; attempt < 8; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 35)),
      );
      await tester.pump(const Duration(milliseconds: 80));
    }
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> open(WidgetTester tester) async {
    await tester.runAsync(() async {
      tester
          .widget<TextButton>(find.byKey(const ValueKey('clear-game')))
          .onPressed!();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await waitIo(tester);
    expect(find.byKey(const ValueKey('confirm-ticket-clear')), findsOneWidget);
  }

  Future<void> confirm(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('confirm-ticket-clear')));
    await tester.pump();
    await waitIo(tester);
    await tester.runAsync(() => operation!);
  }

  testWidgets('cancel does not stop Steam or clear credentials', (
    tester,
  ) async {
    final lua = File(p.join(library.luaRoot, 'Disable', '480.lua'));
    await tester.runAsync(() async {
      await lua.parent.create(recursive: true);
      await lua.writeAsString('setETicket(480,"old")');
    });
    library.running = true;
    await mount(tester);
    await open(tester);
    expect(find.textContaining('setETicket(480'), findsOneWidget);
    Navigator.of(tester.element(find.byType(flapp.SideSheetScaffold))).pop();
    await tester.pumpAndSettle();
    await tester.runAsync(() => operation!);
    expect(registry.writes, isEmpty);
    expect(library.stopCount, 0);
    expect(await tester.runAsync(store.credentialBackups), isEmpty);
    expect(recovery, isNull);
    expect(failure, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final scenario in [(true, true), (true, false), (false, true)]) {
    testWidgets(
      'confirmed clear stops Steam only with Lua and running: $scenario',
      (tester) async {
        final (hasLua, running) = scenario;
        File? lua;
        if (hasLua) {
          final luaFile = File(p.join(library.luaRoot, 'Disable', '480.lua'));
          lua = luaFile;
          await tester.runAsync(() async {
            await luaFile.parent.create(recursive: true);
            await luaFile.writeAsString('addappid(480)\nsetETicket(480,"old")');
          });
        }
        library.running = running;
        await mount(tester);
        await open(tester);
        expect(registry.writes, isEmpty);
        await confirm(tester);
        expect(failure, isNull);
        expect(registry.steamId, isNull);
        expect(registry.values['AppTicket'], isNull);
        expect(library.stopCount, hasLua && running ? 1 : 0);
        expect(await tester.runAsync(store.credentialBackups), hasLength(1));
        if (lua != null) {
          expect(
            await tester.runAsync(lua.readAsString),
            isNot(contains('setETicket')),
          );
        }
        expect(recovery, isNotNull);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'stale preview reports failure without clearing replacement credentials',
    (tester) async {
      await mount(tester);
      await open(tester);
      registry.steamId = '222';
      await confirm(tester);
      expect(
        failure,
        isA<TicketOperationException>().having(
          (error) => error.failure,
          'failure',
          TicketOperationFailure.stalePreview,
        ),
      );
      expect(registry.steamId, '222');
      expect(registry.writes, isEmpty);
      expect(await tester.runAsync(store.credentialBackups), isEmpty);
      expect(recovery, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Steam starting during confirmation blocks Lua changes without stopping it',
    (tester) async {
      final lua = File(p.join(library.luaRoot, '480.lua'));
      const original = 'setETicket(480,"old")';
      await tester.runAsync(() async {
        await lua.parent.create(recursive: true);
        await lua.writeAsString(original);
      });
      await mount(tester);
      await open(tester);
      library.running = true;
      await confirm(tester);
      expect(
        failure,
        isA<StateError>().having(
          (error) => error.message,
          'message',
          lookupAppLocalizations(const Locale('en')).closeSteamToContinue,
        ),
      );
      expect(library.stopCount, 0);
      expect(registry.writes, isEmpty);
      expect(await tester.runAsync(lua.readAsString), original);
      expect(await tester.runAsync(store.credentialBackups), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('success action opens the existing backup restore workflow', (
    tester,
  ) async {
    await mount(tester);
    await open(tester);
    await confirm(tester);
    final texts = lookupAppLocalizations(const Locale('en'));
    expect(recovery?.actionText, texts.ticketRecovery);
    recovery!.action();
    await waitIo(tester);
    expect(find.byType(TicketPage), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ticket-tools-menu')));
    await tester.pumpAndSettle();
    final menu = tester.widget<ui.PopupMenu>(find.byType(ui.PopupMenu));
    final restore = menu.items.singleWhere(
      (item) => item.label == texts.restorePreApplyCredentials,
    );
    expect(restore.subItems, hasLength(1));
    expect(restore.subItems.single.label, 'Fixture game');
    Navigator.of(tester.element(find.byType(ui.PopupMenu))).pop();
    await tester.pumpAndSettle();
    // The popup normally defers its picked action until its route closes.
    // Start the real restore callback in the IO zone after closing the popup.
    await tester.runAsync(() async {
      restore.subItems.single.onPressed!();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await waitIo(tester);
    expect(
      find.byKey(const ValueKey('confirm-ticket-restore')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('confirm-ticket-restore')));
    await waitIo(tester);
    expect(registry.steamId, '111');
    expect(registry.values['AppTicket'], [1, 2, 3]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
