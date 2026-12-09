import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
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
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_widgets.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

void main() {
  for (final paused in [false, true]) {
    testWidgets(
      'both LAN controls stay still across 200ms updates when paused=$paused',
      (tester) async {
        final fixture = await _mountPage(
          tester,
          status: paused
              ? TransferSessionStatus.paused
              : TransferSessionStatus.transferring,
        );
        final buttons = find.byType(TransferPauseButton);
        expect(buttons, findsNWidgets(2));
        final initial = [
          for (var index = 0; index < 2; index++)
            _glyphGeometry(tester, buttons.at(index)),
        ];
        final elements = tester
            .elementList(find.byKey(const ValueKey('transfer-play-pause')))
            .toList();
        expect(elements, hasLength(2));

        for (var sample = 0; sample < 4; sample++) {
          fixture.service.progress();
          await tester.pump();
          for (var index = 0; index < 2; index++) {
            _expectOneSettledIcon(tester, buttons.at(index));
            expect(_glyphGeometry(tester, buttons.at(index)), initial[index]);
          }
          final refreshed = tester
              .elementList(find.byKey(const ValueKey('transfer-play-pause')))
              .toList();
          for (var index = 0; index < elements.length; index++) {
            expect(identical(elements[index], refreshed[index]), isTrue);
          }
          await tester.pump(const Duration(milliseconds: 200));
          for (var index = 0; index < 2; index++) {
            expect(_glyphGeometry(tester, buttons.at(index)), initial[index]);
          }
        }
        for (var index = 0; index < 2; index++) {
          expect(
            _glyph(tester, buttons.at(index)).shapes,
            hasLength(paused ? 1 : 2),
          );
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final pauseIndex in [0, 1]) {
    testWidgets(
      'LAN control $pauseIndex pauses and the other resumes without restarting morph',
      (tester) async {
        final fixture = await _mountPage(tester);
        final buttons = find.byType(TransferPauseButton);
        final running = _glyphGeometry(tester, buttons.first);
        await tester.tap(
          find.descendant(
            of: buttons.at(pauseIndex),
            matching: find.byType(IconButton),
          ),
        );
        await tester.pump();
        expect(fixture.service.calls, ['pause:send:fixture']);
        await tester.pump(const Duration(milliseconds: 100));
        final partial = [
          for (var index = 0; index < 2; index++)
            _glyphGeometry(tester, buttons.at(index)),
        ];
        expect(partial.first, isNot(running));
        fixture.service.progress();
        await tester.pump();
        for (var index = 0; index < 2; index++) {
          _expectOneSettledIcon(tester, buttons.at(index));
          expect(_glyphGeometry(tester, buttons.at(index)), partial[index]);
        }
        await tester.pump(const Duration(milliseconds: 200));
        for (var index = 0; index < 2; index++) {
          expect(_glyph(tester, buttons.at(index)).shapes, hasLength(1));
        }

        await tester.tap(
          find.descendant(
            of: buttons.at(1 - pauseIndex),
            matching: find.byType(IconButton),
          ),
        );
        await tester.pump();
        expect(fixture.service.calls, [
          'pause:send:fixture',
          'resume:send:fixture',
        ]);
        await tester.pump(const Duration(milliseconds: 100));
        final resuming = [
          for (var index = 0; index < 2; index++)
            _glyphGeometry(tester, buttons.at(index)),
        ];
        fixture.service.progress();
        await tester.pump();
        for (var index = 0; index < 2; index++) {
          expect(_glyphGeometry(tester, buttons.at(index)), resuming[index]);
        }
        // Exactly the original 300ms completes the morph despite the refresh.
        await tester.pump(const Duration(milliseconds: 200));
        for (var index = 0; index < 2; index++) {
          expect(_glyphGeometry(tester, buttons.at(index)), running);
          expect(_glyph(tester, buttons.at(index)).shapes, hasLength(2));
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final width in [360.0, 1500.0]) {
    testWidgets('receiver Steam-exit notice stays fully visible at $width', (
      tester,
    ) async {
      await _mountPage(
        tester,
        direction: TransferDirection.receive,
        status: TransferSessionStatus.waitingForSteamExit,
        width: width,
      );
      final notice = find.byKey(const ValueKey('lan-transfer-status-notice'));
      expect(notice, findsOneWidget);
      final message = localizationsFor('en').lanWaitingSteamNotice;
      expect(
        tester.widget<flapp.CommonNotice>(notice).level,
        flapp.MessageLevel.warning,
      );
      final text = find.descendant(of: notice, matching: find.text(message));
      expect(text, findsOneWidget);
      final label = tester.widget<Text>(text);
      expect(label.maxLines, isNull);
      expect(label.overflow, isNot(TextOverflow.ellipsis));
      expect(label.softWrap, isNot(false));
      expect(
        tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
        isFalse,
      );
      final bounds = tester.getRect(notice);
      expect(bounds.top, greaterThanOrEqualTo(ui.pageToolbarHeight));
      expect(bounds.bottom, lessThanOrEqualTo(1100));
      expect(
        find.ancestor(
          of: notice,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Semantics && widget.properties.liveRegion == true,
          ),
        ),
        findsOneWidget,
      );
      expect(find.byType(TransferPauseButton), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('native paused updates freeze the chart until transfer resumes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1500, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late final Directory root;
    late final SettingsStore settings;
    late final TaskCenter tasks;
    late final LibraryService library;
    late final LanTransferService service;
    final engine = _EventEngine();
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('fl-lan-chart-events-');
      final paths = AppPaths(root.path);
      await paths.initialize();
      final steam = Directory('${root.path}/steam');
      await Directory('${steam.path}/steamapps').create(recursive: true);
      settings = SettingsStore(paths);
      await settings.set('steamPath', steam.path);
      tasks = TaskCenter();
      library = LibraryService(paths: paths, settings: settings);
      service = LanTransferService(
        paths: paths,
        settings: settings,
        library: library,
        tasks: tasks,
        engine: engine,
      );
      await service.initialize();
    });
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      service.dispose();
      tasks.dispose();
      library.dispose();
      settings.dispose();
      await tester.runAsync(() => root.delete(recursive: true));
    });
    void emit(TransferSessionStatus status, double speed, double diskSpeed) {
      engine.emitSession({
        'id': 'send:chart',
        'bundleId': 'chart',
        'appId': 42,
        'gameName': 'Chart Fixture',
        'direction': 'send',
        'peerId': 'peer',
        'peerAlias': 'Peer',
        'peerAddress': '127.0.0.1',
        'peerFingerprint': 'PEER',
        'status': status.name,
        'totalBytes': 100 * 1024 * 1024,
        'transferredBytes': 20 * 1024 * 1024,
        'installedBytes': 20 * 1024 * 1024,
        'speed': speed,
        'diskSpeed': diskSpeed,
        'canPause': true,
        'createdAt': DateTime(2026, 12, 4).millisecondsSinceEpoch ~/ 1000,
      });
    }

    emit(TransferSessionStatus.transferring, 10e6, 7e6);
    await tester.pumpWidget(
      TestApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        theme: appui.buildAppTheme(seedColor: const Color(0xff0000ff)),
        home: LanTransferSessionPage(
          service: service,
          settings: settings,
          session: service.sessions.single,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    emit(TransferSessionStatus.transferring, 12e6, 8e6);
    await tester.pump(const Duration(milliseconds: 200));
    final chartFinder = find.byType(ui.LineChart);
    expect(chartFinder, findsNWidgets(2));
    final charts = tester.widgetList<ui.LineChart>(chartFinder).toList();
    final networkChart = charts[0];
    final diskChart = charts[1];
    final revision = networkChart.revision;
    final networkHistory = List<double>.of(networkChart.values);
    final diskHistory = List<double>.of(diskChart.values);
    final networkState = tester.state(chartFinder.at(0));
    final diskState = tester.state(chartFinder.at(1));
    expect(networkHistory, [10e6, 12e6]);
    expect(diskHistory, [7e6, 8e6]);

    for (var update = 0; update < 4; update++) {
      emit(TransferSessionStatus.paused, 0, 0);
      await tester.pump(const Duration(milliseconds: 200));
      final pausedCharts = tester
          .widgetList<ui.LineChart>(chartFinder)
          .toList();
      expect(service.sessions.single.status, TransferSessionStatus.paused);
      expect(service.sessions.single.sampleRevision, revision);
      expect(pausedCharts[0].revision, revision);
      expect(pausedCharts[1].revision, revision);
      expect(pausedCharts[0].values, networkHistory);
      expect(pausedCharts[1].values, diskHistory);
      expect(identical(tester.state(chartFinder.at(0)), networkState), isTrue);
      expect(identical(tester.state(chartFinder.at(1)), diskState), isTrue);
    }
    await tester.pump(const Duration(seconds: 2));
    final idleCharts = tester.widgetList<ui.LineChart>(chartFinder).toList();
    expect(idleCharts[0].revision, revision);
    expect(idleCharts[1].revision, revision);
    expect(idleCharts[0].values, networkHistory);
    expect(idleCharts[1].values, diskHistory);

    emit(TransferSessionStatus.transferring, 18e6, 11e6);
    await tester.pump(const Duration(milliseconds: 200));
    final resumedCharts = tester.widgetList<ui.LineChart>(chartFinder).toList();
    expect(resumedCharts[0].revision, revision + 1);
    expect(resumedCharts[1].revision, revision + 1);
    expect(resumedCharts[0].values, [...networkHistory, 18e6]);
    expect(resumedCharts[1].values, [...diskHistory, 11e6]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'completed sender explains receiver installation and hides actions',
    (tester) async {
      final fixture = await _mountPage(tester);
      expect(find.byType(TransferPauseButton), findsNWidgets(2));
      fixture.service.setStatus(TransferSessionStatus.completed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final notice = find.byKey(const ValueKey('lan-transfer-status-notice'));
      expect(notice, findsOneWidget);
      expect(
        find.descendant(
          of: notice,
          matching: find.text(localizationsFor('en').lanSendCompletedNotice),
        ),
        findsOneWidget,
      );
      expect(
        find.text(localizationsFor('en').lanSendCompleted),
        findsOneWidget,
      );
      expect(find.byType(TransferPauseButton), findsNothing);
      expect(find.byTooltip('Pause transfer'), findsNothing);
      expect(find.byTooltip('Resume transfer'), findsNothing);
      expect(find.byTooltip('Cancel transfer'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}

ui.Glyph _glyph(WidgetTester tester, Finder button) => tester
    .widget<ui.GlyphIcon>(
      find.descendant(of: button, matching: find.byType(ui.GlyphIcon)),
    )
    .glyph;

List<double> _glyphGeometry(WidgetTester tester, Finder button) => [
  for (final shape in _glyph(tester, button).shapes)
    if (shape is ui.GlyphPolyline)
      for (final vertex in shape.vertices) ...[vertex.x, vertex.y],
];

void _expectOneSettledIcon(WidgetTester tester, Finder button) {
  expect(
    find.descendant(of: button, matching: find.byType(ui.GlyphIcon)),
    findsOneWidget,
    reason: 'A progress update must not cross-fade another copy of the icon.',
  );
  for (final transition in tester.widgetList<ScaleTransition>(
    find.descendant(of: button, matching: find.byType(ScaleTransition)),
  )) {
    expect(transition.scale.value, 1);
    expect(transition.scale.status, AnimationStatus.completed);
  }
}

Future<_Fixture> _mountPage(
  WidgetTester tester, {
  TransferSessionStatus status = TransferSessionStatus.transferring,
  TransferDirection direction = TransferDirection.send,
  double width = 1500,
}) async {
  tester.view.physicalSize = Size(width, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final paths = AppPaths('fixture');
  final settings = SettingsStore(paths);
  final tasks = TaskCenter();
  final library = LibraryService(paths: paths, settings: settings);
  final session = TransferSession(
    id: 'send:fixture',
    bundleId: 'fixture',
    appId: 42,
    gameName: 'Fixture Game',
    direction: direction,
    peer: const LanPeer(
      id: 'peer',
      alias: 'Peer',
      address: '127.0.0.1',
      port: lanTransferPort,
      fingerprint: 'PEER',
      trusted: true,
    ),
    status: status,
    totalBytes: 100 * 1024 * 1024,
    transferredBytes: 20 * 1024 * 1024,
    installedBytes: 20 * 1024 * 1024,
    canPause: true,
    createdAt: DateTime(2026, 12, 4),
  );
  final service = _ProgressService(
    paths: paths,
    settings: settings,
    library: library,
    tasks: tasks,
    session: session,
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    service.dispose();
    tasks.dispose();
    library.dispose();
    settings.dispose();
  });
  await tester.pumpWidget(
    TestApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: appLocalizationsDelegates,
      theme: appui.buildAppTheme(seedColor: const Color(0xff0000ff)),
      home: LanTransferSessionPage(
        service: service,
        settings: settings,
        session: session,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 500));
  return _Fixture(service);
}

class _Fixture {
  _Fixture(this.service);

  final _ProgressService service;
}

class _ProgressService extends LanTransferService {
  _ProgressService({
    required super.paths,
    required super.settings,
    required super.library,
    required super.tasks,
    required this.session,
  }) : super(engine: _SilentEngine());

  final TransferSession session;
  final List<String> calls = [];

  @override
  List<TransferSession> get sessions => [session];

  void progress() {
    session.transferredBytes += 1024;
    session.networkBytes += 1024;
    session.sampleRevision++;
    notifyListeners();
  }

  void setStatus(TransferSessionStatus status) {
    session.status = status;
    notifyListeners();
  }

  @override
  Future<void> pause(String sessionId) async {
    calls.add('pause:$sessionId');
    setStatus(TransferSessionStatus.paused);
  }

  @override
  Future<void> resume(String sessionId) async {
    calls.add('resume:$sessionId');
    setStatus(TransferSessionStatus.transferring);
  }
}

class _SilentEngine implements LanTransferEngineTransport {
  @override
  Stream<LanTransferEngineEvent> get events => const Stream.empty();

  @override
  bool get isRunning => true;

  @override
  Future<void> start(String dataDir) async {}

  @override
  Future<dynamic> request(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 45),
  }) async => <String, dynamic>{};

  @override
  Future<void> close() async {}
}

class _EventEngine extends _SilentEngine {
  int _snapshotRevision = 0;
  final StreamController<LanTransferEngineEvent> _events =
      StreamController<LanTransferEngineEvent>.broadcast(sync: true);

  @override
  Stream<LanTransferEngineEvent> get events => _events.stream;

  void emitSession(Map<String, dynamic> session) => _events.add(
    LanTransferEngineEvent('session.updated', {
      ...session,
      'revision': ++_snapshotRevision,
    }),
  );

  @override
  Future<void> close() => _events.close();
}
