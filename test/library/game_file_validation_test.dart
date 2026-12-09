import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:async';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/library/game_file_validation.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

class _Library extends LibraryService {
  _Library()
    : super(
        paths: AppPaths('fixture'),
        settings: SettingsStore(AppPaths('fixture')),
      );

  final requests = <int>[];
  Future<void> Function(int) onRequest = (_) async {};

  @override
  Future<void> validateGameFiles(int appId) {
    requests.add(appId);
    return onRequest(appId);
  }
}

void main() {
  const game = GameEntry(appId: 123, name: 'Fixture game', isInstalled: true);
  final texts = lookupAppLocalizations(const Locale('en'));
  late _Library library;
  late TaskCenter tasks;

  setUp(() {
    library = _Library();
    tasks = TaskCenter();
  });

  tearDown(() {
    library.dispose();
    library.settings.dispose();
    tasks.dispose();
  });

  Future<void> openRequest(
    WidgetTester tester, {
    GameEntry target = game,
  }) async {
    await tester.binding.setSurfaceSize(const Size(1000, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      TestApp(
        theme: appui.buildAppTheme(),
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: flapp.StatusManager(
          child: Builder(
            builder: (context) => TestPage(
              child: Center(
                child: TextButton(
                  key: const ValueKey('request-validation'),
                  onPressed: () => requestGameFileValidation(
                    context,
                    game: target,
                    library: library,
                    tasks: tasks,
                  ),
                  child: const Text('Request validation'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    await tester.tap(find.byKey(const ValueKey('request-validation')));
    await tester.pumpAndSettle();
  }

  Future<void> confirmRequest(WidgetTester tester) async {
    await tester.tap(
      find.widgetWithText(ui.TextButton, texts.validateGameFiles),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('confirmation requests Steam validation for the selected game', (
    tester,
  ) async {
    await openRequest(tester);

    expect(find.byType(ui.AlertDialog), findsOneWidget);
    expect(
      find.text(texts.gameValidationConfirmation(game.name)),
      findsOneWidget,
    );
    expect(library.requests, isEmpty);
    expect(tasks.tasks, isEmpty);

    await confirmRequest(tester);

    expect(library.requests, [game.appId]);
    expect(tasks.tasks.single.appId, game.appId);
    expect(tasks.tasks.single.status, TaskStatus.succeeded);
    expect(find.text(texts.gameValidationRequested(game.name)), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancelling leaves Steam and the task list untouched', (
    tester,
  ) async {
    await openRequest(tester);
    await tester.tap(find.widgetWithText(ui.TextButton, texts.cancel));
    await tester.pumpAndSettle();

    expect(library.requests, isEmpty);
    expect(tasks.tasks, isEmpty);
    expect(find.byType(ui.AlertDialog), findsNothing);
    expect(find.text(texts.gameValidationRequested(game.name)), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a running game shows the exit warning before confirmation', (
    tester,
  ) async {
    await openRequest(tester, target: game.copyWith(isRunning: true));

    expect(find.byType(ui.AlertDialog), findsNothing);
    expect(find.text(texts.gameValidationExitFirst(game.name)), findsOneWidget);
    expect(library.requests, isEmpty);
    expect(tasks.tasks, isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final reason in GameValidationUnavailable.values) {
    testWidgets('Steam validation unavailable: ${reason.name}', (tester) async {
      library.onRequest = (_) async => throw reason;
      await openRequest(tester);
      await confirmRequest(tester);

      final warning = switch (reason) {
        GameValidationUnavailable.running => texts.gameValidationExitFirst(
          game.name,
        ),
        GameValidationUnavailable.notInstalled =>
          texts.gameValidationNotInstalled(game.name),
      };
      expect(library.requests, [game.appId]);
      expect(tasks.tasks.single.status, TaskStatus.failed);
      expect(find.text(warning), findsOneWidget);
      expect(find.text(texts.gameValidationRequested(game.name)), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('request success waits until Steam accepts the launch', (
    tester,
  ) async {
    final pending = Completer<void>();
    library.onRequest = (_) => pending.future;
    await openRequest(tester);
    await confirmRequest(tester);

    expect(library.requests, [game.appId]);
    expect(tasks.tasks.single.status, TaskStatus.running);
    expect(find.text(texts.gameValidationRequested(game.name)), findsNothing);

    pending.complete();
    await tester.pumpAndSettle();

    expect(tasks.tasks.single.status, TaskStatus.succeeded);
    expect(find.text(texts.gameValidationRequested(game.name)), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a rejected Steam request shows an error without success', (
    tester,
  ) async {
    final failure = StateError('Fixture Steam launch failure');
    library.onRequest = (_) async => throw failure;
    await openRequest(tester);
    await confirmRequest(tester);

    expect(tasks.tasks.single.status, TaskStatus.failed);
    expect(tasks.tasks.single.error, same(failure));
    expect(find.text(texts.operationFailedDetails), findsOneWidget);
    expect(find.text(texts.gameValidationRequested(game.name)), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
