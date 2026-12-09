import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:async';

import 'package:fl_steam_lua/core/app_paths.dart';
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

void main() {
  testWidgets('trusted receive explicitly selects a second Steam library', (
    tester,
  ) async {
    final paths = AppPaths('fixture');
    final settings = SettingsStore(paths);
    final library = LibraryService(paths: paths, settings: settings);
    final tasks = TaskCenter();
    final service = _ReceiveService(paths, settings, library, tasks);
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
                  showLanTransferReceiveSheet(
                    context,
                    service: service,
                    offer: LanTransferOffer(
                      sessionId: 'receive:fixture',
                      bundleId: 'fixture',
                      appId: 42,
                      gameName: 'Fixture',
                      installDir: 'Fixture',
                      coverUrl: null,
                      totalBytes: 100,
                      selectedBytes: 100,
                      fileCount: 1,
                      chunkCount: 2,
                      luaEnabled: false,
                      manifestAvailable: true,
                      warnings: const [],
                      peer: const LanPeer(
                        id: 'peer',
                        alias: 'Peer',
                        address: '127.0.0.1',
                        port: lanTransferPort,
                        fingerprint: 'PEER',
                        trusted: true,
                      ),
                      trusted: true,
                      receivedAt: DateTime.now(),
                    ),
                  ).then((_) {}),
                ),
                child: const Text('receive'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('receive'));
      await tester.pumpAndSettle();
      final second = find.byKey(const ValueKey(r'lan-target-E:\SteamLibrary'));
      await tester.ensureVisible(second);
      await tester.tap(second);
      await tester.pump();
      expect(tester.widget<ui.DecorationListItem>(second).isSelected, isTrue);
      expect(service.target, isNull);
      final accept = find.widgetWithText(ui.TonalButton, 'Accept and trust');
      await tester.ensureVisible(accept);
      await tester.tap(accept);
      await tester.pumpAndSettle();
      expect(service.target, r'E:\SteamLibrary');
      expect(tester.takeException(), isNull);
    } finally {
      service.dispose();
      tasks.dispose();
      library.dispose();
      settings.dispose();
    }
  });
}

class _ReceiveService extends LanTransferService {
  _ReceiveService(
    AppPaths paths,
    SettingsStore settings,
    LibraryService library,
    TaskCenter tasks,
  ) : super(paths: paths, settings: settings, library: library, tasks: tasks);

  String? target;

  @override
  Future<List<String>> libraryTargets() async => [
    r'D:\Program Files (x86)\Steam',
    r'E:\SteamLibrary',
  ];

  @override
  Future<void> acceptOffer(
    LanTransferOffer offer, {
    required String targetLibraryRoot,
    required bool remember,
  }) async {
    target = targetLibraryRoot;
  }
}
