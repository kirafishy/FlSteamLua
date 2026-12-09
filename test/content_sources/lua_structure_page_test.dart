import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:async';

import 'package:fl_steam_lua/features/content_sources/lua_import_summary.dart';
import 'package:fl_steam_lua/features/content_sources/lua_structure_page.dart';
import 'package:fl_steam_lua/features/steam_protocol/app_info.dart';
import 'package:fl_steam_lua/features/steam_protocol/steam_dlc_catalog.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

SteamDlcCatalog catalogFor(
  Map<int, SteamDlcInfo> dlcs, {
  Set<int> baseDepotIds = const {100},
}) => SteamDlcCatalog(
  main: const SteamAppInfo(
    appId: 440,
    name: 'Fixture game',
    depots: [],
    dlcAppIds: [],
    data: {},
  ),
  dlcIds: dlcs.keys,
  dlcs: dlcs,
  baseDepotIds: baseDepotIds,
);

Future<void> openAnalysis(
  WidgetTester tester, {
  required LuaImportSummary summary,
  SteamDlcCatalog? catalog,
  Future<SteamDlcCatalog?>? catalogFuture,
}) async {
  await tester.binding.setSurfaceSize(const Size(1200, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    TestApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: appLocalizationsDelegates,
      theme: appui.buildAppTheme(),
      home: TestPage(
        child: flapp.StatusManager(
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () => showLuaStructureSheet(
                context,
                summary: summary,
                catalog: catalog,
                catalogFuture: catalogFuture,
              ),
              child: const Text('Open analysis'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open analysis'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

Finder row(String role, int appId) =>
    find.byKey(ValueKey('lua-structure-$role-$appId'));

Finder rowText(String role, int appId, String text) =>
    find.descendant(of: row(role, appId), matching: find.text(text));

void main() {
  testWidgets('analysis content scrolls behind the shared header scrim', (
    tester,
  ) async {
    await openAnalysis(
      tester,
      summary: LuaImportSummary.parse(
        source: [
          'addappid(440)',
          for (var appId = 900; appId < 930; appId++) 'addappid($appId)',
        ].join('\n'),
        targetAppId: 440,
        storeDlcIds: const [],
      ),
      catalog: catalogFor({}),
    );
    await tester.pumpAndSettle();

    final sheet = find.byType(flapp.SideSheetScaffold);
    final scroll = find.byKey(const ValueKey('lua-structure-scroll'));
    final scrim = find.byKey(const ValueKey('side-sheet-header-scrim'));
    final viewport = tester.getRect(scroll);
    final header = tester.getRect(scrim);
    expect(viewport.top, tester.getTopLeft(sheet).dy);
    expect(tester.getTopLeft(find.byType(ui.Scrollbar)).dy, viewport.top);
    expect(
      tester.getTopLeft(row('target', 440)).dy,
      greaterThan(header.bottom),
    );

    final controller = tester.widget<SingleChildScrollView>(scroll).controller!;
    controller.jumpTo(
      tester.getTopLeft(row('target', 440)).dy - header.center.dy,
    );
    await tester.pump();

    final scrolledRow = tester.getRect(row('target', 440));
    expect(scrolledRow.top, closeTo(header.center.dy, .01));
    expect(scrolledRow.top, greaterThan(viewport.top));
    expect(scrolledRow.top, lessThan(header.bottom));
    expect(tester.getRect(scroll), viewport);
    expect(tester.getRect(scrim), header);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'unconfigured DLC follows configured DLC and empty categories collect last',
    (tester) async {
      final summary = LuaImportSummary.parse(
        source: '''
addappid(440)
addappid(441)
addappid(100)
addappid(900)
''',
        targetAppId: 440,
        storeDlcIds: const [],
      );
      await openAnalysis(
        tester,
        summary: summary,
        catalog: catalogFor({
          441: const SteamDlcInfo(
            appId: 441,
            name: 'Configured expansion',
            depotKind: DlcDepotKind.shared,
          ),
          442: const SteamDlcInfo(
            appId: 442,
            name: 'Missing expansion',
            imageUrl: 'https://example.test/442/header.jpg',
            depotKind: DlcDepotKind.shared,
          ),
        }),
      );
      await tester.pumpAndSettle();

      expect(find.byType(flapp.SideSheetScaffold), findsOneWidget);
      expect(find.text('Unconfigured DLC'), findsOneWidget);
      expect(rowText('missing-dlc', 442, 'Missing expansion'), findsOneWidget);
      expect(rowText('missing-dlc', 442, 'AppID 442'), findsOneWidget);
      final cover = tester.widget<flapp.AppImage>(
        find.descendant(
          of: row('missing-dlc', 442),
          matching: find.byType(flapp.AppImage),
        ),
      );
      expect(cover.url, 'https://example.test/442/header.jpg');
      final orderedRows = [
        row('target', 440),
        row('dlc', 441),
        row('missing-dlc', 442),
        row('depot', 100),
        row('other', 900),
        find.text('No records'),
      ];
      final positions = [
        for (final item in orderedRows) tester.getTopLeft(item).dy,
      ];
      for (var index = 1; index < positions.length; index++) {
        expect(positions[index], greaterThan(positions[index - 1]));
      }
      expect(find.text('No records'), findsOneWidget);
      expect(find.text('Access-token records'), findsOneWidget);
      expect(find.text('Manifest versions in Lua'), findsOneWidget);
      expect(find.text('0'), findsNWidgets(2));
      expect(find.text('None'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'key status distinguishes partial keys, AppID only, unused and unknown depots',
    (tester) async {
      final summary = LuaImportSummary.parse(
        source:
            '''
addappid(440)
addappid(441)
addappid(442)
addappid(443)
addappid(444)
addappid(445)
addappid(300, 1, "${'a' * 64}")
addappid(302, 1, "${'b' * 64}")
''',
        targetAppId: 440,
        storeDlcIds: const [],
      );
      await openAnalysis(
        tester,
        summary: summary,
        catalog: catalogFor({
          441: const SteamDlcInfo(
            appId: 441,
            name: 'Partially keyed',
            depotKind: DlcDepotKind.separate,
            depotIds: {300, 301},
          ),
          442: const SteamDlcInfo(
            appId: 442,
            name: 'Fully keyed',
            depotKind: DlcDepotKind.separate,
            depotIds: {302},
          ),
          443: const SteamDlcInfo(
            appId: 443,
            name: 'Base game content',
            depotKind: DlcDepotKind.shared,
          ),
          444: const SteamDlcInfo(
            appId: 444,
            name: 'Unused placeholder',
            depotKind: DlcDepotKind.shared,
            unusedDepotIds: {303},
          ),
          445: const SteamDlcInfo(appId: 445, name: 'Unconfirmed depot'),
        }),
      );
      await tester.pumpAndSettle();

      expect(rowText('dlc', 441, 'Key included'), findsOneWidget);
      expect(rowText('dlc', 441, 'Missing keys: 1'), findsOneWidget);
      final missingChipFinder = find.descendant(
        of: row('dlc', 441),
        matching: find.byKey(const ValueKey('lua-dlc-missing-keys-441')),
      );
      final missingChip = tester.widget<ui.TonalChip>(missingChipFinder);
      final colorScheme = Theme.of(tester.element(missingChipFinder))
          .colorScheme;
      expect(missingChip.color, colorScheme.errorContainer);
      expect(missingChip.foregroundColor, colorScheme.onErrorContainer);
      final context = tester.element(row('dlc', 441));
      expect(
        find.byTooltip(context.l10n.luaDlcMissingDepotKeys('301')),
        findsOneWidget,
      );
      expect(rowText('dlc', 442, 'Key included'), findsOneWidget);
      expect(
        find.descendant(
          of: row('dlc', 442),
          matching: find.byType(ui.TonalChip),
        ),
        findsNothing,
      );
      expect(rowText('dlc', 443, 'AppID only'), findsOneWidget);
      expect(rowText('dlc', 443, 'Depot not confirmed'), findsNothing);
      expect(rowText('dlc', 444, 'AppID only'), findsOneWidget);
      expect(rowText('dlc', 444, 'Separate depot unused'), findsOneWidget);
      expect(
        find.descendant(
          of: row('dlc', 444),
          matching: find.byType(ui.TonalChip),
        ),
        findsNothing,
      );
      expect(rowText('dlc', 445, 'AppID only'), findsOneWidget);
      expect(rowText('dlc', 445, 'Depot not confirmed'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'linked depot records configure DLC while retaining the depot section',
    (tester) async {
      final summary = LuaImportSummary.parse(
        source:
            '''
addappid(440)
addappid(300, 1, "${'a' * 64}")
addappid(301)
''',
        targetAppId: 440,
        storeDlcIds: const [],
      );
      await openAnalysis(
        tester,
        summary: summary,
        catalog: catalogFor({
          441: const SteamDlcInfo(
            appId: 441,
            name: 'Keyed depot expansion',
            depotKind: DlcDepotKind.separate,
            depotIds: {300},
          ),
          442: const SteamDlcInfo(
            appId: 442,
            name: 'Unkeyed depot expansion',
            depotKind: DlcDepotKind.separate,
            depotIds: {301, 302},
          ),
          443: const SteamDlcInfo(
            appId: 443,
            name: 'Missing expansion',
            depotKind: DlcDepotKind.shared,
          ),
        }),
      );
      await tester.pumpAndSettle();

      expect(rowText('dlc', 441, 'Keyed depot expansion'), findsOneWidget);
      expect(rowText('dlc', 441, 'Key included'), findsOneWidget);
      expect(
        find.descendant(
          of: row('dlc', 441),
          matching: find.byType(ui.TonalChip),
        ),
        findsNothing,
      );
      expect(rowText('dlc', 442, 'Unkeyed depot expansion'), findsOneWidget);
      expect(rowText('dlc', 442, 'AppID only'), findsOneWidget);
      expect(rowText('dlc', 442, 'Missing keys: 2'), findsOneWidget);
      expect(row('missing-dlc', 441), findsNothing);
      expect(row('missing-dlc', 442), findsNothing);
      expect(row('missing-dlc', 443), findsOneWidget);
      expect(rowText('depot', 300, 'Key included'), findsOneWidget);
      expect(rowText('depot', 301, 'AppID only'), findsOneWidget);
      expect(
        summary.apps.map((app) => app.appId),
        isNot(contains(anyOf(441, 442))),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'late catalog enriches names and roles without changing the original summary',
    (tester) async {
      final pending = Completer<SteamDlcCatalog?>();
      final summary = LuaImportSummary.parse(
        source: 'addappid(440)\naddappid(441)\naddappid(100)\n',
        targetAppId: 440,
        storeDlcIds: const [],
      );
      final commands = summary.commands;
      final originalCalls = commands.map((command) => command.luaCall).toList();
      await openAnalysis(
        tester,
        summary: summary,
        catalogFuture: pending.future,
      );
      expect(row('other', 441), findsOneWidget);
      expect(row('other', 100), findsOneWidget);
      expect(find.byType(ui.ActivityIndicator), findsOneWidget);
      expect(find.byKey(const ValueKey('lua-structure-refresh')), findsNothing);

      pending.complete(
        catalogFor({
          441: const SteamDlcInfo(
            appId: 441,
            name: 'Resolved expansion',
            depotKind: DlcDepotKind.shared,
          ),
          442: const SteamDlcInfo(
            appId: 442,
            name: 'Resolved missing expansion',
            depotKind: DlcDepotKind.shared,
          ),
        }),
      );
      await tester.pumpAndSettle();

      expect(row('other', 441), findsNothing);
      expect(row('other', 100), findsNothing);
      expect(rowText('dlc', 441, 'Resolved expansion'), findsOneWidget);
      expect(rowText('target', 440, 'Fixture game'), findsOneWidget);
      expect(row('depot', 100), findsOneWidget);
      expect(
        rowText('missing-dlc', 442, 'Resolved missing expansion'),
        findsOneWidget,
      );
      expect(find.byType(ui.ActivityIndicator), findsNothing);
      expect(summary.commands, same(commands));
      expect(summary.commands.map((command) => command.luaCall), originalCalls);
      expect(
        summary.apps.singleWhere((app) => app.appId == 441).role,
        LuaImportAppRole.other,
      );
      expect(
        summary.apps.singleWhere((app) => app.appId == 100).role,
        LuaImportAppRole.other,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
