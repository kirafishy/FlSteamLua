import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

// Cold enhanced-glass menus and kernel page, then a switch to standard glass.
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as graphics;

import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/kernel/kernel_service.dart';
import 'package:fl_steam_lua/features/kernel/kernel_settings_page.dart';
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import '../../test/helpers/prism_test_app.dart';

final _captureKey = GlobalKey();
final _navigatorKey = GlobalKey<NavigatorState>();
final _host = ValueNotifier<String>('library');
final _quality = ValueNotifier(ui.LiquidGlassQuality.ultra);
final _beats = ValueNotifier(0);
final _frames = <graphics.FrameTiming>[];
final _measurements = <Map<String, Object?>>[];
final _captures = <String>[];
final _errors = <String>[];
final _assertions = <String, bool>{};
final _preloadProbe =
    Platform.environment['FLSTEAMLUA_GLASS_PRELOAD_PROBE'] == '1';
late Directory _output;
late SettingsStore _settings;
late KernelService _kernel;
final _tasks = TaskCenter();
var _networkAttempts = 0;

class _OfflineOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    _networkAttempts++;
    throw StateError('Context-menu fixture must remain offline');
  }
}

List<Element> _elements() {
  final result = <Element>[];
  void visit(Element element) {
    result.add(element);
    element.visitChildren(visit);
  }

  visit(_captureKey.currentContext! as Element);
  return result;
}

void _require(bool value, String name) {
  _assertions[name] = value;
  if (!value) throw StateError(name);
}

List<ui.PopupMenuItem> _items(BuildContext context, String host) {
  final texts = context.l10n;
  return host == 'library'
      ? [
          ui.PopupMenuItem(
            label: texts.launchGame,
            glyph: flapp.AppGlyphs.appsList,
            onPressed: () {},
          ),
          ui.PopupMenuItem(
            label: texts.editScript,
            glyph: flapp.AppGlyphs.code,
            onPressed: () {},
          ),
          ui.PopupMenuItem(
            label: texts.openFolder2,
            glyph: flapp.AppGlyphs.resources,
            onPressed: () {},
          ),
          ui.PopupMenuItem(
            label: texts.settings,
            glyph: flapp.AppGlyphs.settings,
            onPressed: () {},
          ),
          ui.PopupMenuItem(
            label: texts.deleteSource,
            danger: true,
            onPressed: () {},
          ),
        ]
      : [
          ui.PopupMenuItem(
            label: texts.editScript,
            glyph: flapp.AppGlyphs.code,
            onPressed: () {},
          ),
          ui.PopupMenuItem(
            label: texts.configureSource,
            glyph: flapp.AppGlyphs.settings,
            onPressed: () {},
          ),
          ui.PopupMenuItem(
            label: texts.validateScript,
            glyph: flapp.AppGlyphs.verified,
            onPressed: () {},
          ),
          ui.PopupMenuItem(
            label: texts.restoreBuiltInScript,
            glyph: flapp.AppGlyphs.undo,
            onPressed: () {},
          ),
          ui.PopupMenuItem(label: texts.disableSource, onPressed: () {}),
        ];
}

Widget _app() => ValueListenableBuilder<ui.LiquidGlassQuality>(
  valueListenable: _quality,
  builder: (_, quality, child) =>
      ui.LiquidGlassScope(enabled: true, quality: quality, child: child!),
  child: TestApp(
    navigatorKey: _navigatorKey,
    locale: const Locale('zh'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: appLocalizationsDelegates,
    theme: appui.buildAppTheme(),
    scrollBehavior: const ui.BaseScrollBehavior(),
    builder: (_, child) => ui.LiquidGlassHost(
      enabled: true,
      child: Stack(
        children: [
          Positioned.fill(child: child!),
          Positioned(
            left: 24,
            right: 24,
            bottom: 4,
            child: ValueListenableBuilder<int>(
              valueListenable: _beats,
              builder: (_, beat, _) =>
                  ui.LinearProgressIndicator(value: (beat % 100) / 100),
            ),
          ),
        ],
      ),
    ),
    home: ValueListenableBuilder<String>(
      valueListenable: _host,
      builder: (context, host, _) => host == 'kernel'
          ? KernelSettingsPage(
              service: _kernel,
              tasks: _tasks,
              settings: _settings,
            )
          : flapp.AppScaffold(
              title: host == 'library'
                  ? context.l10n.library
                  : context.l10n.contentSources,
              body: Padding(
                padding: const EdgeInsets.fromLTRB(24, 100, 24, 24),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: ui.ContextMenuRegion(
                    key: ValueKey(host),
                    menuItems: _items(context, host),
                    child: SizedBox(
                      width: 400,
                      child: ui.generateSection(
                        items: [
                          ui.DecorationListItem(
                            title: Text(
                              host == 'library' ? '游戏离线样本' : '内容源离线样本',
                            ),
                            subtitle: const Text('ContextMenuRegion'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
    ),
  ),
);

Future<void> _settle([int milliseconds = 700]) async {
  await Future<void>.delayed(Duration(milliseconds: milliseconds));
  WidgetsBinding.instance.scheduleFrame();
  await WidgetsBinding.instance.endOfFrame;
}

Future<void> _capture(String name) async {
  final boundary =
      _captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 1.25);
  try {
    final bytes = await image.toByteData(format: graphics.ImageByteFormat.png);
    await File(p.join(_output.path, '$name.png'))
        .writeAsBytes(bytes!.buffer.asUint8List());
    _captures.add('$name.png');
  } finally {
    image.dispose();
  }
}

int _queueMicroseconds(graphics.FrameTiming frame) =>
    frame.timestampInMicroseconds(graphics.FramePhase.rasterStart) -
    frame.timestampInMicroseconds(graphics.FramePhase.buildFinish);

Future<void> _probePreload() async {
  final started = developer.Timeline.now;
  await graphics.FragmentProgram.fromAsset('assets/fonts/liquid_glass.frag');
  final assetFutureCompleted = developer.Timeline.now;
  // The asset Future does not wait for the engine's async pipeline bootstrap.
  // Keep the heartbeat alive and observe completed raster frames past 2 s.
  await _settle(2000);
  final ended = developer.Timeline.now;
  final frames = await _windowFrames(started, ended);
  _measurements.add({
    'name': 'explicit-preload-probe',
    'startedMicroseconds': started,
    'assetFutureCompletedMicroseconds': assetFutureCompleted,
    'assetFutureDurationMicroseconds': assetFutureCompleted - started,
    'endedMicroseconds': ended,
    'postFutureObservationMicroseconds': ended - assetFutureCompleted,
    'pipelineCompletionAwaited': false,
  });
  _checkFrames(
    'explicit-preload-probe',
    frames,
    started: started,
    ended: ended,
  );
}

Future<void> _open(String host, String name) async {
  _host.value = host;
  await _settle(1100);
  final trigger = _elements()
      .map((element) => element.widget)
      .whereType<GestureDetector>()
      .singleWhere((widget) => widget.onSecondaryTapUp != null);
  final started = developer.Timeline.now;
  final timer = Stopwatch()..start();
  trigger.onSecondaryTapUp!(
    TapUpDetails(
      kind: graphics.PointerDeviceKind.mouse,
      globalPosition: const Offset(170, 150),
    ),
  );
  final callbackMicroseconds = timer.elapsedMicroseconds;
  await WidgetsBinding.instance.endOfFrame;
  final firstBuildMicroseconds = timer.elapsedMicroseconds;
  await _settle(1200);
  final ended = developer.Timeline.now;
  final frames = await _windowFrames(started, ended);
  _measurements.add({
    'name': name,
    'quality': _quality.value.name,
    'callbackMicroseconds': callbackMicroseconds,
    'firstBuildMicroseconds': firstBuildMicroseconds,
    'firstEngineRasterCompletionAfterActionMicroseconds':
        frames
            .firstWhere(
              (frame) =>
                  frame.timestampInMicroseconds(
                    graphics.FramePhase.buildStart,
                  ) >=
                  started,
            )
            .timestampInMicroseconds(graphics.FramePhase.rasterFinish) -
        started,
    'firstRasterMetric': 'First engine frame built after the action; shader visibility is not established.',
    'frames': frames
        .map(
          (frame) => {
            'buildMicroseconds': frame.buildDuration.inMicroseconds,
            'rasterMicroseconds': frame.rasterDuration.inMicroseconds,
            'queueMicroseconds': _queueMicroseconds(frame),
            'totalMicroseconds': frame.totalSpan.inMicroseconds,
          },
        )
        .toList(),
    'maxBuildMicroseconds': frames.fold<int>(
      0,
      (int value, frame) => math.max(value, frame.buildDuration.inMicroseconds),
    ),
    'maxRasterMicroseconds': frames.fold<int>(
      0,
      (int value, frame) =>
          math.max(value, frame.rasterDuration.inMicroseconds),
    ),
    'maxQueueMicroseconds': frames.fold<int>(
      0,
      (value, frame) => math.max(value, _queueMicroseconds(frame)),
    ),
  });
  _checkFrames(name, frames, started: started, ended: ended);
  _require(
    _elements().any((element) => element.widget is ui.PopupMenu),
    '$name-menu-visible',
  );
  await _capture('$name-open');
  _navigatorKey.currentState!.pop();
  await _settle();
  _require(
    !_elements().any((element) => element.widget is ui.PopupMenu),
    '$name-dismissed',
  );

  // Capturing and PNG encoding can stall the raster thread. Observe the cold
  // operation first, then replay it only to illustrate its intermediate state.
  trigger.onSecondaryTapUp!(
    TapUpDetails(
      kind: graphics.PointerDeviceKind.mouse,
      globalPosition: const Offset(170, 150),
    ),
  );
  await _settle(96);
  await _capture('$name-opening');
  await _settle();
  _navigatorKey.currentState!.pop();
  await _settle();
}

Future<List<graphics.FrameTiming>> _windowFrames(int started, int ended) async {
  final deadline = Stopwatch()..start();
  // FrameTiming is batched. Wait for an actual frame begun beyond the end of
  // the measurement; waiting a fixed delay can omit the slow final batch.
  while (!_frames.any(
    (frame) =>
        frame.timestampInMicroseconds(graphics.FramePhase.buildStart) >= ended,
  )) {
    if (deadline.elapsed > const Duration(seconds: 5)) {
      throw TimeoutException(
        'No raster timing received beyond the measurement',
      );
    }
    await _settle(20);
  }
  final ordered = List<graphics.FrameTiming>.of(_frames)
    ..sort(
      (a, b) => a
          .timestampInMicroseconds(graphics.FramePhase.rasterFinish)
          .compareTo(
            b.timestampInMicroseconds(graphics.FramePhase.rasterFinish),
          ),
    );
  final first = ordered.indexWhere(
    (frame) =>
        frame.timestampInMicroseconds(graphics.FramePhase.rasterFinish) >=
        started,
  );
  final last = ordered.indexWhere(
    (frame) =>
        frame.timestampInMicroseconds(graphics.FramePhase.rasterFinish) >=
        ended,
  );
  if (first <= 0 || last < first) {
    throw StateError(
      'Frame window lacks a baseline or completed raster boundary',
    );
  }
  return ordered.sublist(first - 1, last + 1);
}

void _checkFrames(
  String name,
  List<graphics.FrameTiming> frames, {
  required int started,
  required int ended,
  int budgetMicroseconds = 50000,
}) {
  _require(frames.length >= 3, '$name-has-raster-samples');
  final measured = frames.skip(1).toList();
  // A frame may already be queued when the operation starts. Include its
  // remaining latency without charging this window for time before it began.
  int inWindowMicroseconds(graphics.FrameTiming frame) =>
      frame.timestampInMicroseconds(graphics.FramePhase.rasterFinish) -
      math.max(
        started,
        frame.timestampInMicroseconds(graphics.FramePhase.vsyncStart),
      );
  var maxGap = 0;
  for (var index = 1; index < frames.length; index++) {
    final gap =
        frames[index].timestampInMicroseconds(
          graphics.FramePhase.rasterFinish,
        ) -
        frames[index - 1].timestampInMicroseconds(
          graphics.FramePhase.rasterFinish,
        );
    maxGap = math.max(maxGap, gap);
  }
  _measurements.add({
    'name': '$name-frame-budget',
    'quality': _quality.value.name,
    'samples': frames.length,
    'budgetMicroseconds': budgetMicroseconds,
    'startedMicroseconds': started,
    'endedMicroseconds': ended,
    'baselineRasterFinishMicroseconds': frames.first.timestampInMicroseconds(
      graphics.FramePhase.rasterFinish,
    ),
    'lastRasterFinishMicroseconds': frames.last.timestampInMicroseconds(
      graphics.FramePhase.rasterFinish,
    ),
    'rasterFinishMicroseconds': frames
        .map(
          (frame) =>
              frame.timestampInMicroseconds(graphics.FramePhase.rasterFinish),
        )
        .toList(),
    'maxRasterFinishGapMicroseconds': maxGap,
    'maxTotalMicroseconds': measured.fold<int>(
      0,
      (value, frame) => math.max(value, frame.totalSpan.inMicroseconds),
    ),
    'maxInWindowMicroseconds': measured.fold<int>(
      0,
      (value, frame) => math.max(value, inWindowMicroseconds(frame)),
    ),
    'maxQueueMicroseconds': measured.fold<int>(
      0,
      (value, frame) => math.max(value, _queueMicroseconds(frame)),
    ),
    'slowFrames': [
      for (final frame in measured)
        if (inWindowMicroseconds(frame) >= budgetMicroseconds)
          {
            for (final phase in graphics.FramePhase.values)
              if (phase != graphics.FramePhase.rasterFinishWallTime)
                phase.name: frame.timestampInMicroseconds(phase),
            'buildMicroseconds': frame.buildDuration.inMicroseconds,
            'rasterMicroseconds': frame.rasterDuration.inMicroseconds,
            'queueMicroseconds': _queueMicroseconds(frame),
            'vsyncOverheadMicroseconds': frame.vsyncOverhead.inMicroseconds,
            'totalMicroseconds': frame.totalSpan.inMicroseconds,
            'inWindowMicroseconds': inWindowMicroseconds(frame),
          },
    ],
  });
  // Collect cold and repeated actions even when one performance check fails.
  // The final result fails once all measurements and captures are written.
  _assertions['$name-no-frame-stall'] = measured.every(
    (frame) => inWindowMicroseconds(frame) < budgetMicroseconds,
  );
  _assertions['$name-no-raster-finish-gap'] = maxGap < budgetMicroseconds;
}

Future<void> _switchToStandard() async {
  _host.value = 'library';
  await _settle();
  _quality.value = ui.LiquidGlassQuality.standard;
  await _settle();
  final trigger = _elements()
      .map((element) => element.widget)
      .whereType<GestureDetector>()
      .singleWhere((widget) => widget.onSecondaryTapUp != null);
  trigger.onSecondaryTapUp!(
    TapUpDetails(
      kind: graphics.PointerDeviceKind.mouse,
      globalPosition: const Offset(170, 150),
    ),
  );
  await _settle();
  _require(
    _elements().any((element) => element.widget is ui.PopupMenu),
    'standard-menu-visible',
  );
  await _capture('06-standard-menu-open');
  _navigatorKey.currentState!.pop();
  await _settle();
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _output = Directory(Platform.environment['FLSTEAMLUA_VISUAL_OUTPUT']!);
  await _output.create(recursive: true);
  FlutterError.onError = (details) => _errors.add(details.toString());
  graphics.PlatformDispatcher.instance.onError = (error, stack) {
    _errors.add('$error\n$stack');
    return true;
  };
  HttpOverrides.global = _OfflineOverrides();
  final deadline = Timer(const Duration(seconds: 40), () => exit(124));
  var code = 0;
  void timings(List<graphics.FrameTiming> frames) => _frames.addAll(frames);
  WidgetsBinding.instance.addTimingsCallback(timings);
  Timer? heartbeat;
  try {
    final paths = AppPaths(p.join(_output.path, 'fixture', 'app'));
    await paths.initialize();
    _settings = SettingsStore(paths);
    _kernel = KernelService(
      paths: paths,
      settings: _settings,
      client: MockClient((_) async {
        _networkAttempts++;
        throw StateError('Kernel fixture must remain offline');
      }),
    );
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(1280, 900),
        center: false,
        titleBarStyle: TitleBarStyle.hidden,
        windowButtonVisibility: false,
      ),
    );
    await windowManager.setPosition(const Offset(-2400, -1800));
    await windowManager.setSkipTaskbar(true);
    runApp(RepaintBoundary(key: _captureKey, child: _app()));
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
    final interactiveStart = developer.Timeline.now;
    heartbeat = Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => _beats.value++,
    );
    await _settle(1200);
    final startupEnd = developer.Timeline.now;
    _checkFrames(
      'startup',
      await _windowFrames(interactiveStart, startupEnd),
      started: interactiveStart,
      ended: startupEnd,
      budgetMicroseconds: 250000,
    );
    if (_preloadProbe) await _probePreload();
    await _open('library', '01-library-cold');
    await _open('library', '02-library-repeat');
    await _open('sources', '03-sources-first');
    await _open('sources', '04-sources-repeat');
    final kernelStarted = developer.Timeline.now;
    _host.value = 'kernel';
    await _settle(1200);
    final kernelEnded = developer.Timeline.now;
    final kernelFrames = await _windowFrames(kernelStarted, kernelEnded);
    _measurements.add({
      'name': '05-kernel-management',
      'quality': _quality.value.name,
      'frames': kernelFrames
          .map(
            (frame) => {
              'buildMicroseconds': frame.buildDuration.inMicroseconds,
              'rasterMicroseconds': frame.rasterDuration.inMicroseconds,
              'queueMicroseconds': _queueMicroseconds(frame),
              'totalMicroseconds': frame.totalSpan.inMicroseconds,
            },
          )
          .toList(),
    });
    _checkFrames(
      'kernel-page',
      kernelFrames,
      started: kernelStarted,
      ended: kernelEnded,
    );
    await _capture('05-kernel-management-open');
    await _switchToStandard();
    _require(_networkAttempts == 0, 'no-network-attempts');
    _require(_errors.isEmpty, 'no-render-errors');
  } catch (error, stack) {
    _errors.add('$error\n$stack');
    code = 1;
  } finally {
    heartbeat?.cancel();
    WidgetsBinding.instance.removeTimingsCallback(timings);
    if (_errors.isNotEmpty || _assertions.containsValue(false)) code = 1;
    await File(p.join(_output.path, 'render-result.json')).writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'exit': code,
        'errors': _errors,
        'assertions': _assertions,
        'captures': _captures,
        'measurements': _measurements,
        'explicitPreloadProbe': _preloadProbe,
        'testedModes': ['standard', 'ultra'],
        'limitations': [
          'The first glass frame uses its non-shader fallback while requesting the bundled shader; frame timings show any later compile stall.',
          'Startup uses a 250 ms frame budget; menu actions, the kernel page and the optional preload probe use 50 ms. Process start to the first window is not measured.',
          'The first engine raster after an action can be a fallback or heartbeat frame; it does not establish that the shader is visible.',
          'Opening screenshots replay the observed action after timing, so screenshot work cannot contaminate cold measurements.',
          'FrameTiming measures engine raster completion, not native display scanout.',
          'Menu callbacks do not inject operating-system mouse events.',
        ],
        'shaderFiltersSupported': graphics.ImageFilter.isShaderFilterSupported,
        'steamIpc': false,
        'network': false,
        'inputInjection': false,
      }),
      flush: true,
    );
    deadline.cancel();
    exit(code);
  }
}
