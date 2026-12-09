import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:async';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_engine_client.dart';
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_models.dart';
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_page.dart';
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_service.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

void main() {
  testWidgets('closing a transfer page does not cancel its session', (
    tester,
  ) async {
    final paths = AppPaths('fixture');
    final settings = SettingsStore(paths);
    final tasks = TaskCenter();
    final engine = _FakeEngine();
    final library = LibraryService(paths: paths, settings: settings);
    final service = LanTransferService(
      paths: paths,
      settings: settings,
      library: library,
      tasks: tasks,
      engine: engine,
    );
    final session = TransferSession(
      id: 'send:fixture',
      bundleId: 'fixture',
      appId: 42,
      gameName: 'Fixture Game',
      direction: TransferDirection.send,
      peer: const LanPeer(
        id: 'peer',
        alias: 'Peer',
        address: '127.0.0.1',
        port: lanTransferPort,
        fingerprint: 'PEER',
        trusted: true,
      ),
      status: TransferSessionStatus.preparing,
      totalBytes: 100,
      patchedBytes: 120,
      patchFiles: const [
        LanTransferPatchedFile(
          id: 'patch',
          relativePath: 'bin/patch.dll',
          size: 120,
          expectedSize: 100,
          actualSize: 120,
          reason: 'size',
        ),
      ],
      calculationFile: 'bin/patch.dll',
      createdAt: DateTime.now(),
    );

    try {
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
                  openLanTransferSessionPage(
                    context,
                    service: service,
                    settings: settings,
                    session: session,
                  ),
                ),
                child: const Text('open transfer'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open transfer'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(LanTransferSessionPage), findsOneWidget);
      expect(find.text('Fixture Game'), findsWidgets);
      await tester.drag(find.byType(Scrollable).last, const Offset(0, -420));
      await tester.pump();
      await tester.drag(find.byType(Scrollable).last, const Offset(0, -420));
      await tester.pump();
      expect(find.text('Patched game files'), findsOneWidget);
      expect(find.text('bin/patch.dll'), findsOneWidget);
      expect(find.textContaining('File size differs'), findsOneWidget);
      expect(
        find.text('Calculating file differences: bin/patch.dll'),
        findsOneWidget,
      );

      await tester.tap(find.byTooltip('Back'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(LanTransferSessionPage), findsNothing);
      expect(
        engine.requests.where((request) => request.$1 == 'session.cancel'),
        isEmpty,
      );
    } finally {
      service.dispose();
      tasks.dispose();
      library.dispose();
      settings.dispose();
    }
  });

  testWidgets('failed sending session exposes retry', (tester) async {
    final paths = AppPaths('fixture');
    final settings = SettingsStore(paths);
    final tasks = TaskCenter();
    final engine = _FakeEngine();
    final library = LibraryService(paths: paths, settings: settings);
    final service = LanTransferService(
      paths: paths,
      settings: settings,
      library: library,
      tasks: tasks,
      engine: engine,
    );
    final session = TransferSession(
      id: 'send:failed',
      bundleId: 'failed',
      appId: 42,
      gameName: 'Fixture Game',
      direction: TransferDirection.send,
      peer: const LanPeer(
        id: 'peer',
        alias: 'Peer',
        address: '127.0.0.1',
        port: lanTransferPort,
        fingerprint: 'PEER',
        trusted: true,
      ),
      status: TransferSessionStatus.failed,
      totalBytes: 100,
      createdAt: DateTime.now(),
    );

    try {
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
      await tester.tap(find.byTooltip('Retry transfer').first);
      await tester.pump();
      expect(engine.requests.single.$1, 'session.resume');
      expect(engine.requests.single.$2, {'sessionId': 'send:failed'});
    } finally {
      service.dispose();
      tasks.dispose();
      library.dispose();
      settings.dispose();
    }
  });
}

class _FakeEngine implements LanTransferEngineTransport {
  final StreamController<LanTransferEngineEvent> _events =
      StreamController<LanTransferEngineEvent>.broadcast();
  final List<(String, Map<String, dynamic>)> requests = [];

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
    return const <String, dynamic>{};
  }

  @override
  Future<void> close() => _events.close();
}
