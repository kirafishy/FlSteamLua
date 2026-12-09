import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/patching/patch_operation_sheet.dart';
import 'package:fl_steam_lua/features/patching/patching_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/prism_test_app.dart';

void main() {
  late Directory temporary;
  late Directory game;
  late SettingsStore settings;
  late PatchingService service;
  late PatchTarget target;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('patch-selection-test-');
    game = await Directory(p.join(temporary.path, 'game')).create();
    final paths = AppPaths(p.join(temporary.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    service = PatchingService(paths: paths, settings: settings);
    target = PatchTarget(appId: 123, directory: game.path, gameVersion: '100');
  });

  tearDown(() async {
    settings.dispose();
    await temporary.delete(recursive: true);
  });

  Future<PatchInstallPlan> prepare() async {
    await File(p.join(game.path, 'game.exe')).writeAsBytes([1, 2, 3]);
    return service.prepareFiles(
      target,
      {
        'game.exe': Uint8List.fromList([4, 5, 6, 7]),
        'helper.exe': Uint8List.fromList([8, 9]),
        for (var i = 0; i < 250; i++)
          'data-$i.dll': Uint8List.fromList([i % 256]),
      },
      downloadId: 'selection-fixture',
      kind: 'fix',
    );
  }

  Future<BuildContext> mount(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late BuildContext host;
    await tester.pumpWidget(
      TestApp(
        theme: appui.buildAppTheme(),
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        builder: (context, child) => flapp.StatusManager(child: child!),
        home: Builder(
          builder: (context) {
            host = context;
            return const TestPage(child: SizedBox.expand());
          },
        ),
      ),
    );
    return host;
  }

  Finder select(String path) =>
      find.byKey(ValueKey('patch-executable-select-$path'));

  testWidgets('EXE choices show file sizes and other files stay summarized', (
    tester,
  ) async {
    final plan = (await tester.runAsync(prepare))!;
    final host = await mount(tester);
    final closed = showPatchInstallSheet(
      host,
      plan,
      onSelectExecutables: (preserved) =>
          service.selectExecutables(plan, preserved),
    );
    await tester.pumpAndSettle();
    final texts = lookupAppLocalizations(const Locale('en'));

    expect(find.text('game.exe'), findsOneWidget);
    expect(find.text('helper.exe'), findsOneWidget);
    expect(find.textContaining('Current: 3 B'), findsOneWidget);
    expect(find.textContaining('Patch: 4 B'), findsOneWidget);
    expect(find.textContaining(texts.patchExecutableMissing), findsOneWidget);
    expect(tester.widget<ui.Checkbox>(select('game.exe')).value, isTrue);
    expect(find.text('data-0.dll'), findsNothing);
    expect(find.text('data-249.dll'), findsNothing);
    expect(find.text(texts.patchFileCount('250')), findsOneWidget);
    expect(find.byType(ui.DecorationListItem).evaluate().length, lessThan(16));

    await tester.tap(find.byKey(const ValueKey('side-sheet-close')));
    await tester.pumpAndSettle();
    expect(await closed, isNull);
    expect(
      await tester.runAsync(
        () => File(p.join(game.path, 'game.exe')).readAsBytes(),
      ),
      [1, 2, 3],
    );
    expect(
      await tester.runAsync(() => service.installedPatches(game.path)),
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'recalculating EXE choices disables confirmation and returns the new plan',
    (tester) async {
      final plan = (await tester.runAsync(prepare))!;
      final updated = (await tester.runAsync(
        () => service.selectExecutables(plan, {'game.exe'}),
      ))!;
      final response = Completer<PatchInstallPlan>();
      final requests = <Set<String>>[];
      final host = await mount(tester);
      final closed = showPatchInstallSheet(
        host,
        plan,
        onSelectExecutables: (preserved) {
          requests.add(preserved);
          return response.future;
        },
      );
      await tester.pumpAndSettle();
      await tester.tap(select('game.exe'));
      await tester.pump();

      expect(requests, [
        {'game.exe'},
      ]);
      expect(
        tester
            .widget<flapp.SideSheetHeaderButton>(
              find.byKey(const ValueKey('confirm-patch-install')),
            )
            .onPressed,
        isNull,
      );
      expect(
        tester.widget<ui.Checkbox>(select('helper.exe')).onChanged,
        isNull,
      );
      expect(find.byType(ui.ActivityIndicator), findsOneWidget);
      response.complete(updated);
      await tester.pumpAndSettle();
      expect(tester.widget<ui.Checkbox>(select('game.exe')).value, isFalse);
      expect(tester.widget<ui.Checkbox>(select('helper.exe')).value, isTrue);
      final texts = lookupAppLocalizations(const Locale('en'));
      expect(
        find.textContaining(texts.patchExecutablePreserved),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('confirm-patch-install')));
      await tester.pumpAndSettle();
      expect((await closed)!.plan, same(updated));
      expect(
        await tester.runAsync(() => service.installedPatches(game.path)),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'failed EXE recalculation keeps the previous selection and plan',
    (tester) async {
      final plan = (await tester.runAsync(prepare))!;
      final host = await mount(tester);
      final closed = showPatchInstallSheet(
        host,
        plan,
        onSelectExecutables: (_) async =>
            throw StateError('Fixture selection failed'),
      );
      await tester.pumpAndSettle();
      await tester.tap(select('game.exe'));
      await tester.pumpAndSettle();

      expect(tester.widget<ui.Checkbox>(select('game.exe')).value, isTrue);
      expect(
        tester.widget<ui.Checkbox>(select('game.exe')).onChanged,
        isNotNull,
      );
      expect(
        find.text(
          lookupAppLocalizations(const Locale('en')).operationFailedDetails,
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-patch-install')));
      await tester.pumpAndSettle();
      expect((await closed)!.plan, same(plan));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
