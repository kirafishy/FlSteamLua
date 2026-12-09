import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:io';
import 'dart:typed_data';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/steam_process_actions.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/patching/ticket_authorization.dart';
import 'package:fl_steam_lua/features/patching/ticket_authorization_record.dart';
import 'package:fl_steam_lua/features/patching/ticket_page.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/recording_library.dart';

import 'ticket_transaction_test.dart'
    show FixtureTicketRegistry, base64EncodeString, base64DecodeString;
import '../helpers/prism_test_app.dart';

void main() {
  for (final identityUpdate in TicketIdentityUpdate.values) {
    testWidgets(
      'one confirmation applies tickets with identity action ${identityUpdate.name}',
      (tester) async {
        late Directory root;
        late AppPaths paths;
        late SettingsStore settings;
        late TicketAuthorizationStore store;
        late RecordingLibrary library;
        final registry = FixtureTicketRegistry()..steamId = '111';
        final tasks = TaskCenter();
        late File lua;
        var stops = 0;
        var running = true;
        await tester.runAsync(() async {
          root = await Directory.systemTemp.createTemp('ticket-identity-page-');
          paths = AppPaths(p.join(root.path, 'app'));
          settings = SettingsStore(paths);
          library = RecordingLibrary(paths: paths, settings: settings);
          await settings.set('steamPath', root.path);
          lua = File(p.join(root.path, 'config', 'lua', '480.lua'));
          await lua.parent.create(recursive: true);
          await lua.writeAsString(
            'addappid(480)\nsetAppTicket(480,"old-secret")\n',
          );
          store = TicketAuthorizationStore(
            paths: paths,
            library: library,
            registry: registry,
            protect: base64EncodeString,
            unprotect: base64DecodeString,
          );
        });
        await tester.binding.setSurfaceSize(const Size(1200, 1100));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final app = Uint8List(24);
        ByteData.sublistView(app)
          ..setUint32(8, 222, Endian.little)
          ..setUint32(16, 480, Endian.little);
        final ticket = AuthorizationTicket(
          appId: 480,
          steamId: BigInt.from(222),
          appTicket: app,
          eTicket: Uint8List.fromList([8]),
        );
        Future<void> waitIo() async {
          for (var attempt = 0; attempt < 8; attempt++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 40)),
            );
            await tester.pump(const Duration(milliseconds: 80));
          }
          await tester.pump(const Duration(milliseconds: 500));
        }

        try {
          await tester.pumpWidget(
            TestApp(
              locale: const Locale('en'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: appLocalizationsDelegates,
              home: TicketPage(
                paths: paths,
                library: library,
                tasks: tasks,
                settings: settings,
                store: store,
                initialTicket: ticket,
                game: GameEntry(appId: 480, name: 'Fixture', luaPath: lua.path),
                currentAccountReader: () async => '111',
                steamProcess: SteamProcessActions(
                  isRunning: () async => running,
                  start: () async {},
                  restart: () async {},
                  stop: () async {
                    stops++;
                    running = false;
                  },
                ),
              ),
            ),
          );
          await waitIo();
          expect(find.text('Current Steam account'), findsOneWidget);
          expect(find.text('Ticket owner'), findsOneWidget);
          expect(
            find.text('Cached authorization identity for this game'),
            findsOneWidget,
          );
          final apply = find.byKey(const ValueKey('apply-ticket'));
          expect(
            tester.widget<flapp.DashboardIconButton>(apply).onPressed,
            isNotNull,
          );
          await tester.runAsync(() async {
            tester.widget<flapp.DashboardIconButton>(apply).onPressed!();
            await Future<void>.delayed(const Duration(milliseconds: 100));
          });
          await waitIo();
          expect(find.byType(flapp.SideSheetScaffold), findsOneWidget);
          expect(find.textContaining('old-secret'), findsNothing);
          final preserve = tester.widget<ui.Checkbox>(
            find.descendant(
              of: find.byKey(const ValueKey('ticket-identity-preserve')),
              matching: find.byType(ui.Checkbox),
            ),
          );
          expect(preserve.value, isTrue);
          expect(registry.writes, isEmpty);
          if (identityUpdate != TicketIdentityUpdate.preserve) {
            final identityOption = find.byKey(
              ValueKey('ticket-identity-${identityUpdate.name}'),
            );
            await tester.ensureVisible(identityOption);
            await tester.pumpAndSettle();
            await tester.tap(identityOption);
            await tester.pump();
          }
          await tester.tap(find.byKey(const ValueKey('confirm-ticket-apply')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          await waitIo();
          expect(registry.steamId, switch (identityUpdate) {
            TicketIdentityUpdate.preserve => '111',
            TicketIdentityUpdate.ticket => '222',
            TicketIdentityUpdate.clear => null,
          });
          expect(registry.values['ETicket'], [8]);
          expect(stops, 1);
          expect(find.byType(flapp.SideSheetScaffold), findsNothing);
          expect(
            find.byKey(const ValueKey('ticket-identity-warning')),
            identityUpdate == TicketIdentityUpdate.preserve
                ? findsOneWidget
                : findsNothing,
          );
          expect(tasks.tasks.single.status, TaskStatus.succeeded);
          final records = (await tester.runAsync(
            () => TicketAuthorizationRecordStore(paths: paths).load(),
          ))!;
          expect(records, hasLength(1));
          expect(records.single.appId, 480);
          expect(
            records.single.identitySynchronized,
            identityUpdate == TicketIdentityUpdate.ticket,
          );
          expect(find.text('Records'), findsOneWidget);
          expect(find.text('Applied'), findsOneWidget);
          expect(
            (await tester.runAsync(lua.readAsString))!,
            isNot(contains('setAppTicket')),
          );
          if (identityUpdate != TicketIdentityUpdate.preserve) {
            await tester.tap(find.byKey(const ValueKey('ticket-tools-menu')));
            await tester.pump(const Duration(milliseconds: 400));
            final menu = tester.widget<ui.PopupMenu>(find.byType(ui.PopupMenu));
            final restore = menu.items.singleWhere(
              (item) => item.label == 'Restore previous credentials',
            );
            expect(restore.subItems, hasLength(1));
            await tester.runAsync(() async {
              restore.subItems.single.onPressed!();
              await Future<void>.delayed(const Duration(milliseconds: 100));
            });
            await waitIo();
            expect(find.byType(flapp.SideSheetScaffold), findsOneWidget);
            await tester.tap(
              find.byKey(const ValueKey('confirm-ticket-restore')),
            );
            await tester.pump(const Duration(milliseconds: 400));
            await waitIo();
            expect(registry.steamId, '111');
            expect(registry.values, isEmpty);
            expect(
              (await tester.runAsync(lua.readAsString))!,
              contains('setAppTicket(480,"old-secret")'),
            );
            expect(
              tasks.tasks.every((task) => task.status == TaskStatus.succeeded),
              isTrue,
            );
            expect(
              find.byKey(const ValueKey('ticket-identity-warning')),
              findsOneWidget,
            );
          }
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox());
          library.dispose();
          tasks.dispose();
          settings.dispose();
          await tester.runAsync(() => root.delete(recursive: true));
        }
      },
    );
  }
}
