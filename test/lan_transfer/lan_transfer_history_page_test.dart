import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_engine_client.dart';
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_models.dart';
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_page.dart';
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_service.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/prism_test_app.dart';

Finder _key(String value) => find.byKey(ValueKey(value));
Finder _row(String id) => find.byWidgetPredicate(
  (widget) =>
      widget is ui.DecorationListItem &&
      widget.key == ValueKey('lan-history-row-$id'),
);
Finder _remove(String id) => _key('lan-clear-history-$id');
Finder get _clearAll => _key('lan-clear-history');

class _Fixture {
  _Fixture(this.root, this.settings, this.library, this.tasks, this.engine)
    : service = LanTransferService(
        paths: settings.paths,
        settings: settings,
        library: library,
        tasks: tasks,
        engine: engine,
      );

  final Directory root;
  final SettingsStore settings;
  final LibraryService library;
  final TaskCenter tasks;
  final _HistoryEngine engine;
  final LanTransferService service;

  static Future<_Fixture> create(
    WidgetTester tester, {
    bool includePaused = false,
    bool empty = false,
    bool includeBatches = false,
  }) async {
    late _Fixture fixture;
    await tester.runAsync(() async {
      final root = await Directory.systemTemp.createTemp('lan-history-page-');
      final paths = AppPaths(root.path);
      await paths.initialize();
      final steam = await Directory(p.join(root.path, 'Steam', 'steamapps'))
          .create(recursive: true);
      final settings = SettingsStore(paths);
      await settings.set('steamPath', steam.parent.path);
      final tasks = TaskCenter();
      final library = LibraryService(
        paths: paths,
        settings: settings,
        processSnapshotReader: () async => [],
      );
      final engine = _HistoryEngine([
        if (!empty) ...[
          _session('complete', 'completed', 3),
          _session('failed', 'failed', 2),
          _session('cancelled', 'cancelled', 1),
        ],
        if (includePaused) _session('paused', 'paused', 0),
        if (includeBatches) ...[
          _batchSession('finished-one', 'completed', 'finished', 4),
          _batchSession('finished-two', 'failed', 'finished', 3),
          _batchSession('active-one', 'completed', 'active', 2),
          _batchSession('active-two', 'paused', 'active', 1),
        ],
      ]);
      fixture = _Fixture(root, settings, library, tasks, engine);
      await fixture.service.ensureStarted();
    });
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await fixture.service.shutdown();
        fixture.service.dispose();
        fixture.library.dispose();
        fixture.tasks.dispose();
        fixture.settings.dispose();
        await fixture.root.delete(recursive: true);
      });
    });
    return fixture;
  }

  Future<void> mount(
    WidgetTester tester, {
    Size size = const Size(1280, 1350),
    bool openHistory = true,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      TestApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        theme: appui.buildAppTheme(seedColor: const Color(0xff0000ff)),
        builder: (_, child) => flapp.StatusManager(child: child!),
        home: LanTransferPage(
          service: service,
          settings: settings,
          games: const [],
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (openHistory) {
      await tester.tap(find.text('Recent transfers'));
      await tester.pumpAndSettle();
    }
  }
}

void main() {
  testWidgets(
    'history switch waits for its lazy viewport after active transfer',
    (tester) async {
      final fixture = await _Fixture.create(tester, includePaused: true);
      await fixture.mount(
        tester,
        size: const Size(760, 560),
        openHistory: false,
      );
      expect(find.byType(ui.SegmentedControl<int>), findsNothing);
      final outer = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      outer.position.jumpTo(outer.position.maxScrollExtent);
      await tester.pumpAndSettle();
      final segment = tester.widget<ui.SegmentedControl<int>>(
        find.byType(ui.SegmentedControl<int>),
      );
      segment.onChanged(1);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ui.SegmentedControl<int>>(
              find.byType(ui.SegmentedControl<int>),
            )
            .value,
        1,
      );
      expect(_remove('complete'), findsOneWidget);
      expect(
        tester.widget<PageView>(find.byType(PageView)).controller!.page,
        1,
      );
    },
  );

  testWidgets(
    'removing one transfer record closes the row gap without opening details',
    (tester) async {
      final fixture = await _Fixture.create(tester);
      await fixture.mount(tester);
      expect(_remove('complete'), findsOneWidget);
      expect(_remove('failed'), findsOneWidget);
      final followingBefore = tester.getTopLeft(_row('failed')).dy;
      await tester.tap(_remove('complete'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      final followingMiddle = tester.getTopLeft(_row('failed')).dy;
      expect(followingMiddle, lessThan(followingBefore - 1));
      await tester.pumpAndSettle();
      expect(_row('complete'), findsNothing);
      expect(_row('failed'), findsOneWidget);
      expect(_row('cancelled'), findsOneWidget);
      expect(tester.getTopLeft(_row('failed')).dy, lessThan(followingMiddle));
      final request = fixture.engine.requests.singleWhere(
        (entry) => entry.$1 == 'history.clear',
      );
      expect(request.$2, {
        'sessionIds': ['complete'],
      });
      expect(fixture.service.sessions.map((session) => session.id).toSet(), {
        'failed',
        'cancelled',
      });
      expect(find.byType(LanTransferSessionPage), findsNothing);
      expect(
        fixture.engine.requests.where(
          (entry) => entry.$1 == 'cache.clear' || entry.$1 == 'session.cancel',
        ),
        isEmpty,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('bulk history clearing preserves paused transfer and staging', (
    tester,
  ) async {
    final fixture = await _Fixture.create(tester, includePaused: true);
    await fixture.mount(tester);
    final paused = fixture.service.activeSessions.single;
    final trustedPeer = fixture.service.peers.single;
    expect(paused.status, TransferSessionStatus.paused);
    expect(trustedPeer.trusted, isTrue);
    expect(_remove('paused'), findsNothing);
    expect(
      tester.widget<flapp.DashboardIconButton>(_clearAll).onPressed,
      isNotNull,
    );
    await tester.tap(_clearAll);
    await tester.pumpAndSettle();
    expect(fixture.service.sessions, [same(paused)]);
    expect(fixture.service.activeSessions, [same(paused)]);
    expect(fixture.service.peers, [same(trustedPeer)]);
    expect(find.text('Completed transfers will appear here.'), findsOneWidget);
    expect(_row('complete'), findsNothing);
    expect(_row('failed'), findsNothing);
    expect(_row('cancelled'), findsNothing);
    expect(
      tester.widget<flapp.DashboardIconButton>(_clearAll).onPressed,
      isNull,
    );
    expect(fixture.tasks.runningCount, 1);
    expect(fixture.engine.stagingBytes, 4096);
    expect(
      fixture.engine.requests.where(
        (entry) => entry.$1 == 'cache.clear' || entry.$1 == 'session.cancel',
      ),
      isEmpty,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed record removal retains history and restores the action', (
    tester,
  ) async {
    final fixture = await _Fixture.create(tester);
    fixture.engine.failClear = true;
    await fixture.mount(tester);
    final texts = tester.element(find.byType(LanTransferPage)).l10n;
    await tester.tap(_remove('complete'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(_row('complete'), findsOneWidget);
    expect(_row('failed'), findsOneWidget);
    expect(fixture.service.sessions, hasLength(3));
    expect(find.text(texts.operationFailedDetails), findsOneWidget);
    expect(
      tester.widget<flapp.DashboardIconButton>(_remove('complete')).onPressed,
      isNotNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'finished batch removal clears its members and retains active batch',
    (tester) async {
      final fixture = await _Fixture.create(
        tester,
        empty: true,
        includeBatches: true,
      );
      await fixture.mount(tester);
      final clearBatch = _key('lan-clear-history-batch-finished');
      expect(clearBatch, findsOneWidget);
      expect(_key('lan-clear-history-batch-active'), findsNothing);
      await tester.tap(clearBatch);
      await tester.pumpAndSettle();
      expect(_key('lan-history-batch-finished'), findsNothing);
      expect(fixture.service.sessions.map((session) => session.id).toSet(), {
        'active-one',
        'active-two',
      });
      expect(fixture.service.sendBatches.single.isFinished, isFalse);
      expect(
        tester.widget<flapp.DashboardIconButton>(_clearAll).onPressed,
        isNull,
      );
      final request = fixture.engine.requests.singleWhere(
        (entry) => entry.$1 == 'history.clear',
      );
      expect(
        request.$2['sessionIds'],
        unorderedEquals(['finished-one', 'finished-two']),
      );
      expect(find.byType(LanTransferSessionPage), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('empty transfer history disables clearing records', (
    tester,
  ) async {
    final fixture = await _Fixture.create(tester, empty: true);
    await fixture.mount(tester);
    expect(find.text('Completed transfers will appear here.'), findsOneWidget);
    expect(
      tester.widget<flapp.DashboardIconButton>(_clearAll).onPressed,
      isNull,
    );
    expect(
      fixture.engine.requests.where((entry) => entry.$1 == 'history.clear'),
      isEmpty,
    );
    expect(tester.takeException(), isNull);
  });
}

class _HistoryEngine implements LanTransferEngineTransport {
  _HistoryEngine(this.sessions);

  final List<Map<String, dynamic>> sessions;
  final requests = <(String, Map<String, dynamic>)>[];
  final _events = StreamController<LanTransferEngineEvent>.broadcast();
  bool failClear = false;
  final int stagingBytes = 4096;
  var _revision = 5;

  @override
  Stream<LanTransferEngineEvent> get events => _events.stream;
  @override
  bool get isRunning => true;
  @override
  Future<void> start(String dataDir) async {}

  @override
  Future<dynamic> request(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 45),
  }) async {
    requests.add((method, params));
    switch (method) {
      case 'configure':
        return {'fingerprint': 'SELF'};
      case 'session.list':
        return {'sessions': sessions};
      case 'cache.stats':
        return {'bytes': stagingBytes, 'files': 1};
      case 'discovery.start':
        _events.add(
          const LanTransferEngineEvent('peers.changed', {
            'value': [
              {
                'id': 'PEER',
                'alias': 'Peer',
                'address': '127.0.0.1',
                'fingerprint': 'PEER',
                'trusted': true,
              },
            ],
          }),
        );
        return {'running': true};
      case 'history.clear':
        if (failClear) throw StateError('Fixture history write failed');
        final requested = (params['sessionIds'] as List?)
            ?.cast<String>()
            .toSet();
        final removed = sessions
            .where(
              (session) =>
                  {
                    'completed',
                    'failed',
                    'rejected',
                    'cancelled',
                  }.contains(session['status']) &&
                  (requested == null || requested.contains(session['id'])),
            )
            .map((session) => session['id'] as String)
            .toList();
        sessions.removeWhere((session) => removed.contains(session['id']));
        return {'removedIds': removed, 'revision': ++_revision};
      default:
        return <String, dynamic>{};
    }
  }

  @override
  Future<void> close() => _events.close();
}

Map<String, dynamic> _session(String id, String status, int order) => {
  'id': id,
  'bundleId': 'bundle-$id',
  'revision': order + 1,
  'appId': 42,
  'gameName': 'Fixture $id',
  'direction': 'send',
  'peerId': 'PEER',
  'peerAlias': 'Peer',
  'peerAddress': '127.0.0.1',
  'peerFingerprint': 'PEER',
  'status': status,
  'totalBytes': 100,
  'transferredBytes': 100,
  'createdAt': 1730100000 + order,
};

Map<String, dynamic> _batchSession(
  String id,
  String status,
  String batchId,
  int order,
) => {..._session(id, status, order), 'batchId': batchId, 'batchSize': 2};
