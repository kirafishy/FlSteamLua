import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:fl_steam_lua/features/library/lua_editor_page.dart';
import 'package:fl_steam_lua/ui/localization.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Library extends LibraryService {
  _Library(this.result)
    : super(
        paths: AppPaths('fixture'),
        settings: SettingsStore(AppPaths('fixture')),
      );

  final LuaValidationResult result;
  String? saved;

  @override
  Future<String> readLua(int appId) async => 'addappid(10)';

  @override
  Future<LuaValidationResult> saveLua(int appId, String content) async {
    saved = content;
    return result;
  }
}

void main() {
  for (final status in LuaValidationStatus.values) {
    testWidgets('saved Lua remains saved when validation is ${status.name}', (
      tester,
    ) async {
      final library = _Library(
        LuaValidationResult(
          status,
          error: status == LuaValidationStatus.failed
              ? StateError('Fixture launch failure')
              : null,
        ),
      );
      addTearDown(() {
        library.settings.dispose();
        library.dispose();
      });
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final l10n = lookupAppLocalizations(const Locale('en'));
      await tester.pumpWidget(
        MaterialApp(
          theme: ui.buildAppTheme(),
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: ui.StatusManager(
            child: LuaEditorPage(
              library: library,
              game: const GameEntry(
                appId: 10,
                name: 'Fixture',
                luaPath: '10.lua',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      const content = 'addappid(10)\nsetManifestid(11,"123",0)';
      await tester.enterText(find.byType(TextField), content);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('lua-editor-save')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(library.saved, content);
      expect(
        tester
            .widget<IconButton>(find.byKey(const ValueKey('lua-editor-save')))
            .onPressed,
        isNull,
        reason: 'A skipped or failed verification does not undo the Lua save.',
      );
      final expected = switch (status) {
        LuaValidationStatus.notNeeded => l10n.luaSavedTheOriginalWasBackedUp,
        LuaValidationStatus.requested => l10n.luaValidationRequested('Fixture'),
        LuaValidationStatus.skippedRunning => l10n.luaValidationSkippedRunning(
          'Fixture',
        ),
        LuaValidationStatus.skippedKernelUnavailable =>
          l10n.luaValidationSkippedKernelUnavailable('Fixture'),
        LuaValidationStatus.failed => l10n.luaValidationFailed('Fixture'),
      };
      expect(find.text(expected), findsOneWidget);
      if (status == LuaValidationStatus.failed) {
        await tester.tap(find.text(l10n.details));
        await tester.pumpAndSettle();
        expect(find.textContaining('Fixture launch failure'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
