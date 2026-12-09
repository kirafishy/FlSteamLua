import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:async';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_models.dart';
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_page.dart';
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_service.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

const _peer = LanPeer(
  id: 'peer',
  alias: 'Peer',
  address: '127.0.0.1',
  port: lanTransferPort,
  fingerprint: 'PEER',
  trusted: true,
);

const _secondPeer = LanPeer(
  id: 'second',
  alias: 'Second PC',
  address: '127.0.0.2',
  port: lanTransferPort,
  fingerprint: 'SECOND',
  trusted: true,
);

void main() {
  testWidgets('selected receivers share one attachment selection', (
    tester,
  ) async {
    final fixture = _Fixture();
    fixture.service.availablePeers = const [_peer, _secondPeer];
    try {
      await _openSheet(tester, fixture);
      expect(find.text('Selected 1 devices'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('lan-peer-SECOND')));
      await tester.pump();
      expect(find.text('Selected 2 devices'), findsOneWidget);
      expect(find.byType(ui.SelectionCheck), findsNWidgets(2));
      await _openExtras(tester);
      await tester.ensureVisible(find.text('mods/first.bin'));
      await tester.tap(find.text('mods/first.bin'));
      await tester.pump();
      await tester.tap(find.byTooltip('Confirm'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      final send = find.widgetWithText(ui.TonalButton, 'Send game');
      await _reveal(tester, send);
      await tester.tap(send);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(fixture.service.sentPeerIds, ['PEER', 'SECOND']);
      expect(fixture.service.selected, {'first'});
      expect(fixture.service.compression, isFalse);
      expect(fixture.service.discarded, isEmpty);
    } finally {
      await tester.pumpWidget(const SizedBox());
      fixture.dispose();
    }
  });

  testWidgets('preparation skips confirmation and lists size-different files', (
    tester,
  ) async {
    final fixture = _Fixture();
    fixture.service.plan = _planWithFiles(
      const [],
      officialFiles: 0,
    ).copyWithPatchedFiles();
    try {
      await _openSheet(tester, fixture);
      expect(fixture.service.prepareCalls, 1);
      expect(fixture.service.prepareRequests, [42]);
      expect(
        find.textContaining('Preparation only marks obvious size differences'),
        findsOneWidget,
      );
      final candidate = find.widgetWithText(
        ui.DecorationListItem,
        'Patched game files',
      );
      expect(candidate, findsOneWidget);
      await _reveal(tester, candidate);
      await tester.tap(candidate);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('bin/patch.dll'), findsOneWidget);
      expect(find.textContaining('120 B · File size differs'), findsOneWidget);
      expect(find.text('100 B'), findsOneWidget);
      expect(find.text('Patched game files detected'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      final send = find.widgetWithText(ui.TonalButton, 'Send game');
      await _reveal(tester, send);
      await tester.tap(send);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(fixture.service.sentPeerIds, ['PEER']);
    } finally {
      await tester.pumpWidget(const SizedBox());
      fixture.dispose();
    }
  });

  testWidgets('receiver selection can be cleared and compression is opt in', (
    tester,
  ) async {
    final fixture = _Fixture();
    fixture.service.plan = _planWithFiles(const [], officialFiles: 1);
    try {
      await _openSheet(tester, fixture);
      await tester.tap(find.byKey(const ValueKey('lan-peer-PEER')));
      await tester.pump();
      final send = find.widgetWithText(ui.TonalButton, 'Send game');
      await _reveal(tester, send);
      expect(tester.widget<ui.TonalButton>(send).onPressed, isNull);
      final peer = find.byKey(const ValueKey('lan-peer-PEER'));
      await _reveal(tester, peer, delta: -160);
      await tester.tap(peer);
      await tester.pump();
      final compression = find.byType(ui.Switch);
      await _reveal(tester, compression);
      await tester.tap(compression);
      await tester.pump();
      await _reveal(tester, send);
      await tester.tap(send);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(fixture.service.sentPeerIds, ['PEER']);
      expect(fixture.service.compression, isTrue);
    } finally {
      await tester.pumpWidget(const SizedBox());
      fixture.dispose();
    }
  });

  testWidgets('closing an unsent plan discards it', (tester) async {
    final fixture = _Fixture();
    try {
      await _openSheet(tester, fixture);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(fixture.service.discarded, ['plan']);
    } finally {
      fixture.dispose();
    }
  });

  testWidgets('a plan prepared after closing the sheet is discarded', (
    tester,
  ) async {
    final fixture = _Fixture();
    final prepare = Completer<LanTransferPlanSummary>();
    fixture.service.preparation = prepare.future;
    try {
      await _openSheet(tester, fixture);
      await tester.pumpWidget(const SizedBox());
      prepare.complete(_plan);
      await tester.pump();
      expect(fixture.service.discarded, ['plan']);
    } finally {
      fixture.dispose();
    }
  });

  testWidgets('extras are selected independently and sent plans stay alive', (
    tester,
  ) async {
    final fixture = _Fixture();
    try {
      await _openSheet(tester, fixture);
      await _openExtras(tester);
      final firstFile = find.text('mods/first.bin');
      await tester.ensureVisible(firstFile);
      await tester.tap(firstFile);
      await tester.pump();
      await tester.tap(find.byTooltip('Confirm'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      final send = find.widgetWithText(ui.TonalButton, 'Send game');
      await _reveal(tester, send);
      await tester.tap(send);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(fixture.service.selected, {'first'});
      expect(fixture.service.discarded, isEmpty);
    } finally {
      fixture.dispose();
    }
  });

  testWidgets('disabled Lua is shown and counted alongside game files', (
    tester,
  ) async {
    final fixture = _Fixture();
    fixture.service.plan = _planWithFiles(
      const [],
      luaAvailable: true,
      officialFiles: 1,
    );
    try {
      await _openSheet(tester, fixture);
      expect(find.text('1 · 0 B · 42.lua · Lua disabled'), findsOneWidget);
      final send = find.widgetWithText(ui.TonalButton, 'Send game');
      await _reveal(tester, send);
      await tester.tap(send);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(fixture.service.selected, isEmpty);
      expect(fixture.service.discarded, isEmpty);
    } finally {
      fixture.dispose();
    }
  });

  testWidgets(
    'optional-file picker builds visible rows and searches all files',
    (tester) async {
      final fixture = _Fixture();
      fixture.service.plan = _planWithFiles([
        for (var index = 0; index < 10000; index++)
          LanTransferOptionalFile(
            id: '$index',
            relativePath: 'mods/file_$index.bin',
            size: 100,
            category: 'extra',
          ),
      ]);
      try {
        await _openSheet(tester, fixture);
        await _openExtras(tester);
        final fileSwitches = find.descendant(
          of: find.byType(flapp.SideSheetScaffold).last,
          matching: find.byType(ui.Switch),
        );
        expect(fileSwitches.evaluate().length, lessThan(50));
        expect(find.text('mods/file_9999.bin'), findsNothing);
        await tester.tap(find.byTooltip('Search'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.enterText(find.byType(TextField).last, 'file_9999');
        await tester.pump();
        expect(find.text('mods/file_9999.bin'), findsOneWidget);
        expect(fileSwitches, findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox());
        fixture.dispose();
      }
    },
  );

  testWidgets('Lua without game files or manifests does not start a transfer', (
    tester,
  ) async {
    final fixture = _Fixture();
    fixture.service.plan = _planWithFiles(const [], luaAvailable: true);
    try {
      await _openSheet(tester, fixture);
      final send = find.widgetWithText(ui.TonalButton, 'Send game');
      await _reveal(tester, send);
      await tester.tap(send);
      await tester.pump();
      expect(fixture.service.selected, isNull);
      expect(find.byType(flapp.SideSheetScaffold), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      expect(fixture.service.discarded, ['plan']);
    } finally {
      fixture.dispose();
    }
  });
}

Future<void> _openExtras(WidgetTester tester) async {
  final extras = find.widgetWithText(
    ui.DecorationListItem,
    'Additional files and mods',
  );
  await _reveal(tester, extras);
  await tester.tap(extras);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> _reveal(
  WidgetTester tester,
  Finder target, {
  double delta = 160,
}) async {
  await tester.scrollUntilVisible(
    target,
    delta,
    scrollable: find.byType(Scrollable).last,
  );
  await tester.pump();
  await Scrollable.ensureVisible(tester.element(target), alignment: .5);
  await tester.pump();
}

Future<void> _openSheet(WidgetTester tester, _Fixture fixture) async {
  await tester.pumpWidget(
    TestApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: appLocalizationsDelegates,
      theme: appui.buildAppTheme(seedColor: const Color(0xff0000ff)),
      home: Builder(
        builder: (context) => TestPage(
          child: TextButton(
            onPressed: () => unawaited(
              showLanTransferSendSheet(
                context,
                service: fixture.service,
                settings: fixture.settings,
                game: const GameEntry(appId: 42, name: 'Fixture'),
                initialPeerId: _peer.fingerprint,
              ),
            ),
            child: const Text('open send'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open send'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

class _Fixture {
  _Fixture() {
    service = _Service(
      paths: paths,
      settings: settings,
      library: library,
      tasks: tasks,
    );
  }

  final paths = AppPaths('fixture');
  late final settings = SettingsStore(paths);
  late final library = LibraryService(paths: paths, settings: settings);
  final tasks = TaskCenter();
  late final _Service service;

  void dispose() {
    service.dispose();
    tasks.dispose();
    library.dispose();
    settings.dispose();
  }
}

class _Service extends LanTransferService {
  _Service({
    required super.paths,
    required super.settings,
    required super.library,
    required super.tasks,
  });

  final discarded = <String>[];
  final prepareRequests = <int>[];
  int prepareCalls = 0;
  Set<String>? selected;
  Future<LanTransferPlanSummary>? preparation;
  LanTransferPlanSummary plan = _plan;
  List<LanPeer> availablePeers = const [_peer];
  List<String>? sentPeerIds;
  bool? compression;

  @override
  List<LanPeer> get peers => availablePeers;

  @override
  Future<LanTransferPlanSummary> prepare(
    GameEntry game, {
    TaskContext? task,
  }) async {
    prepareCalls++;
    prepareRequests.add(game.appId);
    return preparation ?? plan;
  }

  @override
  Future<void> discardPlan(String planId) async {
    discarded.add(planId);
  }

  @override
  Future<TransferSession> send(
    LanPeer peer,
    LanTransferPlanSummary plan,
    Set<String> selectedOptionalIds, {
    bool compressionEnabled = false,
  }) async {
    selected = Set.of(selectedOptionalIds);
    sentPeerIds = [peer.fingerprint];
    compression = compressionEnabled;
    return TransferSession(
      id: 'send:plan',
      bundleId: 'plan',
      appId: 42,
      gameName: 'Fixture',
      direction: TransferDirection.send,
      peer: peer,
      status: TransferSessionStatus.preparing,
      totalBytes: 100,
      createdAt: DateTime.now(),
    );
  }

  @override
  Future<SessionBatch> sendBatch(
    List<LanPeer> peers,
    LanTransferPlanSummary plan,
    Set<String> selectedOptionalIds, {
    bool compressionEnabled = false,
  }) async {
    selected = Set.of(selectedOptionalIds);
    sentPeerIds = peers.map((peer) => peer.fingerprint).toList();
    compression = compressionEnabled;
    return SessionBatch(
      id: 'batch',
      sessions: [
        for (final peer in peers)
          TransferSession(
            id: 'send:${peer.id}',
            bundleId: 'plan',
            batchId: 'batch',
            batchSize: peers.length,
            appId: 42,
            gameName: 'Fixture',
            direction: TransferDirection.send,
            peer: peer,
            status: TransferSessionStatus.queued,
            totalBytes: 100,
            createdAt: DateTime.now(),
          ),
      ],
    );
  }
}

const _plan = LanTransferPlanSummary(
  planId: 'plan',
  appId: 42,
  gameName: 'Fixture',
  installDir: 'Fixture',
  coverUrl: null,
  luaAvailable: false,
  luaEnabled: false,
  manifestAvailable: true,
  selectedBytes: 0,
  officialBytes: 0,
  manifestBytes: 0,
  optionalBytes: 200,
  officialFiles: 0,
  manifestFiles: 0,
  chunkCount: 2,
  warnings: [],
  optionalFiles: [
    LanTransferOptionalFile(
      id: 'first',
      relativePath: 'mods/first.bin',
      size: 100,
      category: 'extra',
    ),
    LanTransferOptionalFile(
      id: 'second',
      relativePath: 'mods/second.bin',
      size: 100,
      category: 'extra',
    ),
  ],
);

extension on LanTransferPlanSummary {
  LanTransferPlanSummary copyWithPatchedFiles() => LanTransferPlanSummary(
    planId: planId,
    appId: appId,
    gameName: gameName,
    installDir: installDir,
    coverUrl: coverUrl,
    luaAvailable: luaAvailable,
    luaEnabled: luaEnabled,
    manifestAvailable: manifestAvailable,
    selectedBytes: selectedBytes,
    officialBytes: officialBytes,
    manifestBytes: manifestBytes,
    optionalBytes: optionalBytes,
    officialFiles: officialFiles,
    manifestFiles: manifestFiles,
    chunkCount: chunkCount,
    warnings: warnings,
    optionalFiles: optionalFiles,
    patchedBytes: 120,
    patchedFiles: const [
      LanTransferPatchedFile(
        id: 'patch',
        relativePath: 'bin/patch.dll',
        size: 120,
        expectedSize: 100,
        actualSize: 120,
        reason: 'size',
      ),
    ],
  );
}

LanTransferPlanSummary _planWithFiles(
  List<LanTransferOptionalFile> files, {
  bool luaAvailable = false,
  int officialFiles = 0,
}) => LanTransferPlanSummary(
  planId: 'plan',
  appId: 42,
  gameName: 'Fixture',
  installDir: 'Fixture',
  coverUrl: null,
  luaAvailable: luaAvailable,
  luaEnabled: false,
  manifestAvailable: true,
  selectedBytes: officialFiles * 100,
  officialBytes: officialFiles * 100,
  manifestBytes: 0,
  optionalBytes: files.length * 100,
  officialFiles: officialFiles,
  manifestFiles: 0,
  chunkCount: files.length + officialFiles,
  warnings: const [],
  optionalFiles: files,
);
