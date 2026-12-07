import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/library/local_game_picker.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:fl_steam_lua/features/tools/conversion_inputs.dart';
import 'package:fl_steam_lua/features/tools/conversion_page.dart';
import 'package:fl_steam_lua/features/tools/ks_lua_converter.dart';
import 'package:fl_steam_lua/features/tools/lua_vdf_converter.dart';
import 'package:fl_steam_lua/features/tools/tools_service.dart';
import 'package:fl_steam_lua/ui/localization.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _Picker extends FilePicker {
  List<String> files = [];
  String? directory;
  List<String>? requestedExtensions;
  bool? requestedMultiple;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    void Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    requestedExtensions = allowedExtensions;
    requestedMultiple = allowMultiple;
    return FilePickerResult([
      for (final path in files)
        PlatformFile(name: p.basename(path), path: path, size: 0),
    ]);
  }

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    bool lockParentWindow = false,
    String? initialDirectory,
  }) async => directory;
}

class _WaitingKsConverter extends KsLuaConverter {
  final completed = Completer<List<ConversionResult>>();
  List<ConversionInput>? inputs;
  String? outputDirectory;
  bool? deleteSource;
  bool? overwrite;

  @override
  Future<List<ConversionResult>> convertFiles(
    List<ConversionInput> inputs, {
    required String outputDirectory,
    TaskContext? task,
    String locale = 'en',
    void Function(ConversionResult)? onResult,
    bool deleteSource = false,
    bool overwrite = false,
  }) {
    this.inputs = List.of(inputs);
    this.outputDirectory = outputDirectory;
    this.deleteSource = deleteSource;
    this.overwrite = overwrite;
    return completed.future.then((results) {
      for (final result in results) {
        onResult?.call(result);
      }
      return results;
    });
  }
}

void main() {
  late Directory root;
  late ToolsService service;
  late SettingsStore settings;
  late TaskCenter tasks;
  late _Picker picker;
  FilePicker? previousPicker;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('flsteam-conversion-ui-');
    final paths = AppPaths(p.join(root.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    final library = LibraryService(paths: paths, settings: settings);
    addTearDown(library.dispose);
    service = ToolsService(paths: paths, settings: settings, library: library);
    tasks = TaskCenter();
    picker = _Picker();
    try {
      previousPicker = FilePicker.platform;
    } catch (_) {
      previousPicker = null;
    }
    FilePicker.platform = picker;
  });

  tearDown(() async {
    if (previousPicker != null) FilePicker.platform = previousPicker!;
    service.dispose();
    settings.dispose();
    tasks.dispose();
    await root.delete(recursive: true);
  });

  Future<File> makeFile(String relative, String content) async {
    final file = File(p.normalize(p.join(root.path, relative)));
    await file.parent.create(recursive: true);
    await file.writeAsString(content);
    return file;
  }

  Future<void> mount(
    WidgetTester tester,
    Widget page, {
    Size viewport = const Size(1120, 820),
    bool desktopScrollbars = false,
  }) async {
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: desktopScrollbars
            ? ui.buildAppTheme().copyWith(platform: TargetPlatform.windows)
            : ui.buildAppTheme(),
        scrollBehavior: desktopScrollbars
            ? const ui.BaseScrollBehavior()
            : null,
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: page,
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder action(String name) => find.byKey(ValueKey('conversion-$name'));
  Finder row(String path) => find.byKey(ValueKey('conversion-file-$path'));

  testWidgets('short conversion workspace keeps symmetric page-edge inset', (
    tester,
  ) async {
    await mount(
      tester,
      ToolConverterPage(service: service, tasks: tasks),
      viewport: const Size(1120, 500),
      desktopScrollbars: true,
    );

    final pageRect = tester.getRect(find.byType(ui.CommonScaffold));
    final cards = find.byType(ui.CommonCard).evaluate().toList();
    expect(cards.length, greaterThanOrEqualTo(2));
    final contentRect = cards
        .map(
          (element) => tester.getRect(
            find.byElementPredicate((candidate) => candidate == element),
          ),
        )
        .reduce((left, right) => left.expandToInclude(right));

    expect(contentRect.left - pageRect.left, 24);
    expect(pageRect.right - contentRect.right, 24);
    expect(
      find.byWidgetPredicate((widget) => widget is RawScrollbar),
      findsNWidgets(2),
      reason: 'The workspace and queue scroll independently.',
    );
    expect(
      find.ancestor(
        of: find.byType(SingleChildScrollView),
        matching: find.byWidgetPredicate((widget) => widget is RawScrollbar),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  Future<void> settleUntil(
    WidgetTester tester,
    bool Function() completed,
  ) async {
    for (var attempt = 0; attempt < 50 && !completed(); attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(
      completed(),
      isTrue,
      reason: 'Conversion interaction did not finish',
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.runAsync(() => tester.tap(finder));
    await tester.pump();
  }

  testWidgets('one queue accepts dropped files and directories without tabs', (
    tester,
  ) async {
    late File lua;
    late File nested;
    late File extra;
    await tester.runAsync(() async {
      lua = await makeFile('source/480.lua', 'addappid(480)\n');
      nested = await makeFile('source/child/481.vdf', '"depots" {}');
      extra = await makeFile('extra/482.acf', '"depots" {}');
      await makeFile('source/ignored.txt', 'not a supported file');
    });
    await mount(tester, ToolConverterPage(service: service, tasks: tasks));
    expect(find.byType(ui.SegmentedControl<bool>), findsNothing);
    expect(find.byType(TabBar), findsNothing);
    expect(find.byType(AppIdPickerField), findsOneWidget);
    expect(action('pick-files'), findsOneWidget);
    expect(action('pick-folder'), findsOneWidget);
    final drop = tester.widget<DropTarget>(find.byType(DropTarget));
    drop.onDragEntered!(
      DropEventDetails(localPosition: Offset.zero, globalPosition: Offset.zero),
    );
    await tester.pump();
    expect(find.text('Drop files or folders here'), findsWidgets);
    await tester.runAsync(() async {
      drop.onDragDone!(
        DropDoneDetails(
          files: [
            DropItemFile(lua.path),
            DropItemDirectory(lua.parent.path, []),
          ],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
    });
    await settleUntil(tester, () => row(nested.path).evaluate().isNotEmpty);
    expect(row(lua.path), findsOneWidget);
    expect(row(nested.path), findsOneWidget);
    expect(find.text('ignored.txt'), findsNothing);

    picker.files = [extra.path];
    await tap(tester, action('pick-files'));
    await settleUntil(tester, () => row(extra.path).evaluate().isNotEmpty);
    expect(picker.requestedMultiple, isTrue);
    expect(picker.requestedExtensions, unorderedEquals(['lua', 'vdf', 'acf']));
    expect(row(lua.path), findsOneWidget);
    expect(row(nested.path), findsOneWidget);
    expect(row(extra.path), findsOneWidget);

    tester.view.physicalSize = const Size(640, 760);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tap(tester, action('clear'));
    await tester.pumpAndSettle();
    expect(row(lua.path), findsNothing);
    expect(row(nested.path), findsNothing);
    expect(row(extra.path), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Lua file picker converts through the same queue into output', (
    tester,
  ) async {
    const input =
        'addappid(480)\n'
        'addappid(481,1,"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")\n';
    late File source;
    await tester.runAsync(() async {
      source = await makeFile('480.lua', input);
    });
    await mount(tester, ToolConverterPage(service: service, tasks: tasks));
    picker.files = [source.path];
    await tap(tester, action('pick-files'));
    await settleUntil(tester, () => row(source.path).evaluate().isNotEmpty);
    picker.directory = p.join(root.path, 'output');
    await tap(tester, action('output'));
    await tester.pumpAndSettle();
    await tap(tester, action('convert'));
    await settleUntil(
      tester,
      () => tasks.tasks.isNotEmpty && tasks.runningCount == 0,
    );
    await tester.runAsync(() async {
      final converted = File(p.join(root.path, 'output', '480.vdf'));
      expect(await converted.exists(), isTrue);
      expect(await converted.readAsString(), contains('DecryptionKey'));
      expect(await source.readAsString(), input);
    });
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('changing output excludes and restores nested folder inputs', (
    tester,
  ) async {
    late File source;
    late File previousOutput;
    await tester.runAsync(() async {
      source = await makeFile('source/480.lua', 'addappid(480)\n');
      previousOutput = await makeFile('source/out/481.vdf', '"depots" {}');
    });
    await mount(tester, ToolConverterPage(service: service, tasks: tasks));
    picker.directory = source.parent.path;
    await tap(tester, action('pick-folder'));
    await settleUntil(
      tester,
      () => row(previousOutput.path).evaluate().isNotEmpty,
    );
    expect(row(source.path), findsOneWidget);

    picker.directory = previousOutput.parent.path;
    await tap(tester, action('output'));
    await tester.pumpAndSettle();
    expect(row(source.path), findsOneWidget);
    expect(row(previousOutput.path), findsNothing);

    picker.directory = p.join(root.path, 'another-output');
    await tap(tester, action('output'));
    await tester.pumpAndSettle();
    expect(row(source.path), findsOneWidget);
    expect(row(previousOutput.path), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('KS folder drop defaults the output to that folder', (
    tester,
  ) async {
    late File source;
    await tester.runAsync(() async {
      source = await makeFile('ks-drop/480.ks', 'addappid(480)\n');
    });
    await mount(tester, KsLuaConverterPage(service: service, tasks: tasks));
    final drop = tester.widget<DropTarget>(find.byType(DropTarget));
    await tester.runAsync(() async {
      drop.onDragDone!(
        DropDoneDetails(
          files: [DropItemDirectory(source.parent.path, [])],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
    });
    await settleUntil(tester, () => row(source.path).evaluate().isNotEmpty);
    expect(find.text(source.parent.path), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'KS conversion keeps viewport and controls fixed while progress changes',
    (tester) async {
      late File source;
      await tester.runAsync(() async {
        source = await makeFile('ks-layout/480.ks', 'addappid(480)\n');
      });
      final converter = _WaitingKsConverter();
      await mount(
        tester,
        KsLuaConverterPage(
          service: service,
          tasks: tasks,
          converter: converter,
        ),
      );
      picker.files = [source.path];
      await tap(tester, action('pick-files'));
      await settleUntil(tester, () => row(source.path).evaluate().isNotEmpty);
      picker.directory = p.join(root.path, 'layout-output');
      await tap(tester, action('output'));
      await tester.pumpAndSettle();

      Map<String, Rect> geometry(Finder primaryAction) => {
        'viewport': tester.getRect(
          find.byType(ui.KeyedAnimatedList<ConversionInput>),
        ),
        'output': tester.getRect(action('output')),
        'primaryAction': tester.getRect(primaryAction),
      };

      final before = geometry(action('convert'));
      await tap(tester, action('convert'));
      final stages = <String, Map<String, Rect>>{};
      final cancel = find.widgetWithText(ui.TonalButton, 'Cancel');
      stages['running-start'] = geometry(cancel);
      await tester.pump(const Duration(milliseconds: 80));
      stages['running-80ms'] = geometry(cancel);
      await tester.pump(const Duration(milliseconds: 170));
      stages['running-250ms'] = geometry(cancel);
      expect(tasks.runningCount, 1);
      converter.completed.complete([
        ConversionResult(
          source.path,
          output: p.join(picker.directory!, '480.lua'),
        ),
      ]);
      await settleUntil(tester, () => tasks.runningCount == 0);
      stages['finished'] = geometry(action('convert'));
      await tester.pumpWidget(const SizedBox.shrink());

      for (final stage in stages.entries) {
        expect(
          stage.value['viewport'],
          before['viewport'],
          reason: '${stage.key} viewport',
        );
        expect(
          stage.value['output'],
          before['output'],
          reason: '${stage.key} output',
        );
        expect(
          stage.value['primaryAction']!.top,
          before['primaryAction']!.top,
          reason: '${stage.key} primary action top',
        );
        expect(
          stage.value['primaryAction']!.height,
          before['primaryAction']!.height,
          reason: '${stage.key} primary action height',
        );
      }
    },
  );

  testWidgets(
    'KS page filters inputs, preserves chosen output and passes write options',
    (tester) async {
      late File source;
      late File nested;
      late File ignoredLua;
      late File picked;
      late File dropped;
      await tester.runAsync(() async {
        source = await makeFile('ks-source/480.ks', 'addappid(480)\n');
        nested = await makeFile('ks-source/nested/481.ks', 'addappid(481)\n');
        ignoredLua = await makeFile('ks-source/ignored.lua', 'addappid(482)\n');
        picked = await makeFile('picked/483.ks', 'addappid(483)\n');
        dropped = await makeFile('dropped/484.ks', 'addappid(484)\n');
        await makeFile('dropped/ignored.lua', 'addappid(485)\n');
        await makeFile('ks-source/ignored.vdf', '"depots" {}');
      });
      final converter = _WaitingKsConverter();
      await mount(
        tester,
        KsLuaConverterPage(
          service: service,
          tasks: tasks,
          converter: converter,
        ),
      );
      expect(find.text('KS to Lua'), findsOneWidget);
      expect(find.byType(AppIdPickerField), findsNothing);
      expect(find.byType(ui.SegmentedControl<bool>), findsNothing);
      expect(
        tester.widget<ui.CommonSwitch>(action('delete-source')).value,
        isFalse,
      );
      expect(
        tester.widget<ui.CommonSwitch>(action('overwrite')).value,
        isFalse,
      );
      picker.directory = source.parent.path;
      await tap(tester, action('pick-folder'));
      await settleUntil(tester, () => row(nested.path).evaluate().isNotEmpty);
      expect(row(source.path), findsOneWidget);
      expect(row(ignoredLua.path), findsNothing);
      expect(find.text('ignored.vdf'), findsNothing);
      expect(find.text(source.parent.path), findsOneWidget);

      picker.files = [picked.path, ignoredLua.path];
      await tap(tester, action('pick-files'));
      await settleUntil(tester, () => row(picked.path).evaluate().isNotEmpty);
      expect(picker.requestedExtensions, ['ks']);
      expect(row(ignoredLua.path), findsNothing);

      picker.directory = p.join(root.path, 'ks-output');
      await tap(tester, action('output'));
      await tester.pumpAndSettle();
      final drop = tester.widget<DropTarget>(find.byType(DropTarget));
      await tester.runAsync(() async {
        drop.onDragDone!(
          DropDoneDetails(
            files: [
              DropItemDirectory(dropped.parent.path, []),
              DropItemFile(ignoredLua.path),
            ],
            localPosition: Offset.zero,
            globalPosition: Offset.zero,
          ),
        );
      });
      await settleUntil(tester, () => row(dropped.path).evaluate().isNotEmpty);
      expect(find.text(picker.directory!), findsOneWidget);
      expect(row(ignoredLua.path), findsNothing);
      expect(find.text('ignored.lua'), findsNothing);
      await tap(tester, action('delete-source'));
      await tap(tester, action('overwrite'));
      expect(
        tester.widget<ui.CommonSwitch>(action('delete-source')).value,
        isTrue,
      );
      expect(tester.widget<ui.CommonSwitch>(action('overwrite')).value, isTrue);
      await tap(tester, action('convert'));
      await tester.pump();
      expect(
        converter.inputs?.map((input) => input.path),
        unorderedEquals([source.path, nested.path, picked.path, dropped.path]),
      );
      expect(converter.outputDirectory, picker.directory);
      expect(converter.deleteSource, isTrue);
      expect(converter.overwrite, isTrue);
      expect(
        tester.widget<DropTarget>(find.byType(DropTarget)).enable,
        isFalse,
      );
      expect(
        tester.widget<ui.CommonSwitch>(action('delete-source')).onChanged,
        isNull,
      );
      expect(
        tester.widget<ui.CommonSwitch>(action('overwrite')).onChanged,
        isNull,
      );
      converter.completed.complete([
        for (final input in converter.inputs!)
          ConversionResult(
            input.path,
            output: p.join(
              picker.directory!,
              '${p.basenameWithoutExtension(input.path)}.lua',
            ),
          ),
      ]);
      await settleUntil(tester, () => tasks.runningCount == 0);
      expect(tester.widget<DropTarget>(find.byType(DropTarget)).enable, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
