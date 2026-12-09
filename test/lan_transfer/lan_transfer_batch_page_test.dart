import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_models.dart';
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_page.dart';
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_service.dart';
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_widgets.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

void main() {
  for (final paused in [false, true]) {
    testWidgets(
      'batch action icons stay settled across 200ms updates when paused=$paused',
      (tester) async {
        final fixture = await _mountRefreshingBatch(tester, paused: paused);
        final controls = find.byWidgetPredicate(
          (widget) => widget is flapp.DashboardIconButton,
        );
        expect(find.byType(LanTransferBatchPage), findsOneWidget);
        expect(find.byType(TransferPauseButton), findsNWidgets(3));
        expect(controls, findsNWidgets(12));
        final elements = [
          for (var index = 0; index < 12; index++)
            tester.element(_icon(controls.at(index))),
        ];
        final geometry = [
          for (var index = 0; index < 12; index++)
            _geometry(tester, controls.at(index)),
        ];

        for (var update = 0; update < 4; update++) {
          fixture.service.progress();
          await tester.pump();
          for (final elapsed in [
            Duration.zero,
            const Duration(milliseconds: 50),
            const Duration(milliseconds: 150),
          ]) {
            if (elapsed != Duration.zero) await tester.pump(elapsed);
            for (var index = 0; index < 12; index++) {
              final control = controls.at(index);
              _expectSettledIcon(tester, control);
              expect(_geometry(tester, control), geometry[index]);
              expect(tester.element(_icon(control)), same(elements[index]));
            }
          }
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('preparing difference calculation keeps pause icons stable', (
    tester,
  ) async {
    final fixture = await _mountRefreshingBatch(
      tester,
      activeStatus: TransferSessionStatus.preparing,
    );
    final controls = find.byType(TransferPauseButton);
    final geometry = [
      for (var index = 0; index < controls.evaluate().length; index++)
        _geometry(
          tester,
          find.descendant(
            of: controls.at(index),
            matching: find.byWidgetPredicate(
              (widget) => widget is flapp.DashboardIconButton,
            ),
          ),
        ),
    ];

    expect(controls, findsNWidgets(3));
    for (var update = 0; update < 4; update++) {
      fixture.service.progress();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      for (var index = 0; index < 3; index++) {
        final button = find.descendant(
          of: controls.at(index),
          matching: find.byWidgetPredicate(
            (widget) => widget is flapp.DashboardIconButton,
          ),
        );
        _expectSettledIcon(tester, button);
        expect(_geometry(tester, button), geometry[index]);
      }
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'batch pause and resume keep the device state transition feedback',
    (tester) async {
      final fixture = await _mountRefreshingBatch(tester);
      final deviceControls = find.byType(TransferPauseButton);
      final running = _geometry(tester, deviceControls.first);
      await tester.tap(find.byTooltip('Pause all'));
      await tester.pump();
      expect(fixture.service.batchActions, ['pause:batch']);
      expect(
        fixture.service.values.every(
          (session) => session.status == TransferSessionStatus.paused,
        ),
        isTrue,
      );
      await tester.pump(const Duration(milliseconds: 100));
      final pausing = _geometry(tester, deviceControls.first);
      expect(pausing, isNot(running));
      fixture.service.progress();
      await tester.pump();
      expect(_geometry(tester, deviceControls.first), pausing);
      await tester.pump(const Duration(milliseconds: 200));
      for (var index = 0; index < 3; index++) {
        _expectSettledIcon(tester, deviceControls.at(index));
        expect(
          tester
              .widget<ui.GlyphIcon>(_icon(deviceControls.at(index)))
              .glyph
              .shapes,
          hasLength(1),
        );
      }

      await tester.tap(find.byTooltip('Resume paused devices'));
      await tester.pump();
      expect(fixture.service.batchActions, ['pause:batch', 'resume:batch']);
      expect(
        fixture.service.values.every(
          (session) => session.status == TransferSessionStatus.transferring,
        ),
        isTrue,
      );
      await tester.pump(const Duration(milliseconds: 100));
      final resuming = _geometry(tester, deviceControls.first);
      fixture.service.progress();
      await tester.pump();
      expect(_geometry(tester, deviceControls.first), resuming);
      await tester.pump(const Duration(milliseconds: 200));
      for (var index = 0; index < 3; index++) {
        _expectSettledIcon(tester, deviceControls.at(index));
        expect(_geometry(tester, deviceControls.at(index)), running);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'batch details show independent results and retry only a failed device',
    (tester) async {
      final fixture = _Fixture();
      try {
        await tester.pumpWidget(
          _app(
            LanTransferSessionPage(
              service: fixture.service,
              settings: fixture.settings,
              session: fixture.service.values.first,
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(LanTransferBatchPage), findsOneWidget);
        expect(find.text('Fixture Game · 3 devices'), findsOneWidget);
        expect(find.text('First PC'), findsOneWidget);
        expect(find.text('Second PC'), findsOneWidget);
        expect(find.text('Third PC'), findsOneWidget);
        expect(
          find.text(
            '1 completed · 1 active · 1 failed · 0 rejected · 0 cancelled',
          ),
          findsOneWidget,
        );
        expect(find.text('30 B/s'), findsOneWidget);

        final failedRow = find.byKey(
          const ValueKey('lan-batch-device-send:third'),
        );
        await tester.ensureVisible(failedRow);
        await tester.tap(
          find.descendant(
            of: failedRow,
            matching: find.byTooltip('Retry transfer'),
          ),
        );
        await tester.pump();
        expect(fixture.service.resumed, ['send:third']);
        expect(
          fixture.service.values.first.status,
          TransferSessionStatus.completed,
        );
        expect(
          find.text(
            '1 completed · 2 active · 0 failed · 0 rejected · 0 cancelled',
          ),
          findsOneWidget,
        );
        expect(find.text('Waiting for a transfer slot'), findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox());
        fixture.dispose();
      }
    },
  );

  testWidgets('batch device detail reuses the single-device page', (
    tester,
  ) async {
    final fixture = _Fixture();
    try {
      await tester.pumpWidget(
        _app(
          LanTransferBatchPage(
            service: fixture.service,
            settings: fixture.settings,
            batchId: 'batch',
          ),
        ),
      );
      await tester.tap(find.byTooltip('View device transfer').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final page = tester.widget<LanTransferSessionPage>(
        find.byType(LanTransferSessionPage),
      );
      expect(page.singleDevice, isTrue);
      expect(page.session.id, 'send:first');
      expect(find.byTooltip('View all devices'), findsOneWidget);
      expect(find.text('Sending completed'), findsWidgets);
      expect(fixture.service.cancelled, isEmpty);
    } finally {
      await tester.pumpWidget(const SizedBox());
      fixture.dispose();
    }
  });

  testWidgets('rejected device keeps its result and can be retried', (
    tester,
  ) async {
    final fixture = _Fixture();
    fixture.service.values.last.status = TransferSessionStatus.rejected;
    try {
      await tester.pumpWidget(
        _app(
          LanTransferBatchPage(
            service: fixture.service,
            settings: fixture.settings,
            batchId: 'batch',
          ),
        ),
      );
      expect(
        find.text(
          '1 completed · 1 active · 0 failed · 1 rejected · 0 cancelled',
        ),
        findsOneWidget,
      );
      expect(find.text('Rejected'), findsOneWidget);
      expect(
        find.byTooltip('Retry failed or rejected devices'),
        findsOneWidget,
      );
      final rejectedRow = find.byKey(
        const ValueKey('lan-batch-device-send:third'),
      );
      await tester.ensureVisible(rejectedRow);
      await tester.tap(
        find.descendant(
          of: rejectedRow,
          matching: find.byTooltip('Retry transfer'),
        ),
      );
      await tester.pump();
      expect(fixture.service.resumed, ['send:third']);
      expect(
        fixture.service.values.first.status,
        TransferSessionStatus.completed,
      );
      expect(
        find.text(
          '1 completed · 2 active · 0 failed · 0 rejected · 0 cancelled',
        ),
        findsOneWidget,
      );
    } finally {
      await tester.pumpWidget(const SizedBox());
      fixture.dispose();
    }
  });
}

Finder _icon(Finder control) =>
    find.descendant(of: control, matching: find.byType(ui.GlyphIcon));

List<double> _geometry(WidgetTester tester, Finder control) => [
  for (final shape in tester.widget<ui.GlyphIcon>(_icon(control)).glyph.shapes)
    if (shape is ui.GlyphPolyline)
      for (final vertex in shape.vertices) ...[vertex.x, vertex.y],
];

void _expectSettledIcon(WidgetTester tester, Finder control) {
  final button = tester.widget<IconButton>(
    find.descendant(of: control, matching: find.byType(IconButton)),
  );
  expect(
    _icon(control),
    findsOneWidget,
    reason:
        '${button.tooltip} must not keep an outgoing icon after a progress update',
  );
  for (final fade in tester.widgetList<FadeTransition>(
    find.descendant(of: control, matching: find.byType(FadeTransition)),
  )) {
    expect(fade.opacity.value, 1, reason: button.tooltip);
    expect(
      fade.opacity.status,
      AnimationStatus.completed,
      reason: button.tooltip,
    );
  }
  for (final scale in tester.widgetList<ScaleTransition>(
    find.descendant(of: control, matching: find.byType(ScaleTransition)),
  )) {
    expect(scale.scale.value, 1, reason: button.tooltip);
    expect(
      scale.scale.status,
      AnimationStatus.completed,
      reason: button.tooltip,
    );
  }
}

Future<_Fixture> _mountRefreshingBatch(
  WidgetTester tester, {
  bool paused = false,
  TransferSessionStatus? activeStatus,
}) async {
  tester.view.physicalSize = const Size(1500, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final fixture = _Fixture();
  fixture.service.values
    ..clear()
    ..addAll([
      for (final id in ['first', 'second', 'third'])
        _session(
          id,
          id,
          activeStatus ??
              (paused
                  ? TransferSessionStatus.paused
                  : TransferSessionStatus.transferring),
        ),
    ]);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    fixture.dispose();
  });
  await tester.pumpWidget(
    _app(
      LanTransferBatchPage(
        service: fixture.service,
        settings: fixture.settings,
        batchId: 'batch',
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 500));
  return fixture;
}

Widget _app(Widget home) => TestApp(
  locale: const Locale('en'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: appLocalizationsDelegates,
  theme: appui.buildAppTheme(seedColor: const Color(0xff0000ff)),
  home: home,
);

class _Fixture {
  final paths = AppPaths('fixture');
  late final settings = SettingsStore(paths);
  final tasks = TaskCenter();
  late final library = LibraryService(paths: paths, settings: settings);
  late final service = _BatchService(
    paths: paths,
    settings: settings,
    tasks: tasks,
    library: library,
  );

  void dispose() {
    service.dispose();
    tasks.dispose();
    library.dispose();
    settings.dispose();
  }
}

class _BatchService extends LanTransferService {
  _BatchService({
    required super.paths,
    required super.settings,
    required super.tasks,
    required super.library,
  });

  final values = [
    _session('first', 'First PC', TransferSessionStatus.completed),
    _session('second', 'Second PC', TransferSessionStatus.transferring),
    _session('third', 'Third PC', TransferSessionStatus.failed),
  ];
  final resumed = <String>[];
  final cancelled = <String>[];
  final batchActions = <String>[];

  void progress() {
    for (final session in values) {
      session.transferredBytes++;
      session.networkBytes++;
      session.sampleRevision++;
    }
    notifyListeners();
  }

  @override
  Future<BatchActionResult> pauseBatch(String batchId) async {
    batchActions.add('pause:$batchId');
    for (final session in values.where((session) => !session.isTerminal)) {
      session.status = TransferSessionStatus.paused;
    }
    notifyListeners();
    return BatchActionResult(
      batchId: batchId,
      sessions: batchSessions(batchId),
    );
  }

  @override
  Future<BatchActionResult> resumeBatch(String batchId) async {
    batchActions.add('resume:$batchId');
    for (final session in values.where(
      (session) => session.status == TransferSessionStatus.paused,
    )) {
      session.status = TransferSessionStatus.transferring;
    }
    notifyListeners();
    return BatchActionResult(
      batchId: batchId,
      sessions: batchSessions(batchId),
    );
  }

  @override
  List<TransferSession> get sessions => List.unmodifiable(values);

  @override
  List<TransferSession> batchSessions(String batchId) => values
      .where((session) => session.batchId == batchId)
      .toList(growable: false);

  @override
  SessionBatch? batch(String batchId) =>
      SessionBatch(id: batchId, sessions: batchSessions(batchId));

  @override
  Future<void> resume(String sessionId) async {
    resumed.add(sessionId);
    values.singleWhere((session) => session.id == sessionId).status =
        TransferSessionStatus.queued;
    notifyListeners();
  }

  @override
  Future<void> cancel(String sessionId) async {
    cancelled.add(sessionId);
  }
}

TransferSession _session(
  String id,
  String alias,
  TransferSessionStatus status,
) => TransferSession(
  id: 'send:$id',
  bundleId: 'bundle',
  batchId: 'batch',
  batchSize: 3,
  appId: 42,
  gameName: 'Fixture Game',
  direction: TransferDirection.send,
  peer: LanPeer(
    id: id,
    alias: alias,
    address: '127.0.0.1',
    port: lanTransferPort,
    fingerprint: id,
    trusted: true,
  ),
  status: status,
  totalBytes: 100,
  transferredBytes: status == TransferSessionStatus.completed ? 100 : 50,
  speed: status == TransferSessionStatus.transferring ? 30 : 0,
  canPause: true,
  createdAt: DateTime(2026, 12, 4),
);
