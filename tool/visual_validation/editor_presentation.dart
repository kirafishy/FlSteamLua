// Offline rendering of the production editor and its host presentation.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as graphics;

import 'package:code_forge/code_forge.dart';
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/app/presentation/window_header.dart' as appui;
import 'package:fl_steam_lua/app/startup_glass.dart';
import 'package:fl_steam_lua/features/content_sources/content_sources_page.dart';
import 'package:fl_steam_lua/features/editor/editor_development_guide.dart';
import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:flapp_ui/code_forge_presentation.dart';
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:window_manager/window_manager.dart';

import '../../test/helpers/prism_test_app.dart';

const _script = '''async function download(ctx) {
  const mode = "offline-preview";
  const paletteColor = "#5C6BC0";
  const addresses = {
    depotKeysUrl: "https://example.org/depotkeys.json",
    tokenKeysUrl: "https://example.org/appaccesstokens.json"
  };
  ctx.log("Resolved " + mode);
  return addresses;
}
''';
const _initialColor = Color(0x665c6bc0);
const _confirmedRgb = Color(0xff269d70);
const _cancelledRgb = Color(0xffd95674);
const _pixelRatio = 1.25;
const _presentation = FlappCodeForgePresentation();
final _captureKey = GlobalKey();
final _navigatorKey = GlobalKey<NavigatorState>();
final _textScale = ValueNotifier<double>(1);
final _glass = ValueNotifier<ui.LiquidGlassQuality?>(null);
final _assertions = <String, bool>{};
final _captures = <String>[];
final _errors = <String>[];
final _geometry = <String, List<double>>{};
final _networkAttempts = <String>[];
late Directory _output;
var _selectedColor = _initialColor;

class _OfflineOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _OfflineClient();
}

class _OfflineClient implements HttpClient {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isSetter || invocation.memberName == #close) return null;
    final call = '${invocation.memberName} ${invocation.positionalArguments}';
    _networkAttempts.add(call);
    throw StateError('Unexpected network request in editor fixture: $call');
  }
}

List<Element> _elements([Element? root]) {
  final result = <Element>[];
  void visit(Element element) {
    result.add(element);
    element.visitChildren(visit);
  }

  visit(root ?? _captureKey.currentContext! as Element);
  return result;
}

Element _ofType<T extends Widget>([Element? root]) =>
    _elements(root).singleWhere((element) => element.widget is T);

Element _keyed(String key) =>
    _elements().singleWhere((element) => element.widget.key == ValueKey(key));

bool _hasKey(String key) =>
    _elements().any((element) => element.widget.key == ValueKey(key));

String _text(Element root) =>
    _elements(root)
        .map((element) => element.widget)
        .whereType<Text>()
        .map((widget) => widget.data ?? widget.textSpan?.toPlainText() ?? '')
        .join('\n');

Rect _rect(Element element) {
  final box = element.findRenderObject()! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

void _remember(String key, Rect bounds) {
  _geometry[key] = [bounds.left, bounds.top, bounds.width, bounds.height];
}

void _require(bool value, String name) {
  _assertions[name] = value;
  if (!value) throw StateError(name);
}

Future<void> _frame([int milliseconds = 100]) async {
  await Future<void>.delayed(Duration(milliseconds: milliseconds));
  WidgetsBinding.instance.scheduleFrame();
  await WidgetsBinding.instance.endOfFrame;
}

Future<void> _waitFor(bool Function() ready, String name) async {
  for (var attempt = 0; attempt < 30; attempt++) {
    await _frame();
    if (ready()) {
      _require(true, name);
      return;
    }
  }
  _require(false, name);
}

CodeForge get _code => _ofType<CodeForge>().widget as CodeForge;

flapp.CodeEditorController get _document =>
    (_ofType<flapp.CommonCodeEditor>().widget as flapp.CommonCodeEditor)
        .controller;

void _checkEditor(String sample) {
  final editor = _rect(_ofType<flapp.CommonCodeEditor>());
  final page = _rect(_ofType<DynamicSubscriptionScriptPage>());
  final toolbar = _rect(_ofType<flapp.ToolbarSearchBar>());
  final firstLine = editor.top + _code.innerPadding!.top;
  _remember('$sample-editor', editor);
  _remember('$sample-toolbar', toolbar);
  _geometry['$sample-first-line'] = [firstLine, toolbar.bottom];
  _require(_document.text == _script, '$sample-script-is-preserved');
  _require(
    _code.controller!.getLineText(0) == 'async function download(ctx) {',
    '$sample-code-receives-script-text',
  );
  _require(
    _code.presentation is FlappCodeForgePresentation &&
        _code.controller!.lspConfig == null,
    '$sample-uses-host-presentation-without-language-server',
  );
  _require(
    editor.width > 0 &&
        editor.height > 100 &&
        editor.bottom <= page.bottom &&
        firstLine >= toolbar.bottom - 1,
    '$sample-editor-text-clears-toolbar',
  );
  for (final name in ['search', 'save']) {
    final bounds = _rect(_keyed('dynamic-subscription-script-$name'));
    _remember('$sample-$name', bounds);
    _require(
      bounds.width > 0 && bounds.height > 0 && page.contains(bounds.center),
      '$sample-$name-action-is-visible',
    );
  }
}

void _checkSaveGlass(String sample, {required bool enabled}) {
  final save = _keyed('dynamic-subscription-script-save');
  final action = save.widget as flapp.DashboardIconButton;
  final pane = _ofType<ui.LiquidGlass>(save);
  final saveBounds = _rect(save);
  final paneBounds = _rect(pane);
  final searchBounds = _rect(_keyed('dynamic-subscription-script-search'));
  _remember('$sample-save', saveBounds);
  _remember('$sample-save-pane', paneBounds);
  _require(
    (action.onPressed != null) == enabled,
    '$sample-save-matches-document-dirty-state',
  );
  _require(
    ui.TonalButtonTheme.glassOf(save) &&
        paneBounds.size == Size.square(ui.TonalButtonSize.bar.button) &&
        saveBounds.size == paneBounds.size &&
        (saveBounds.center.dy - searchBounds.center.dy).abs() < .1,
    '$sample-save-has-aligned-bar-sized-glass-pane',
  );
}

Future<void> _checkEditorInk(
  graphics.Image image,
  RenderRepaintBoundary boundary,
  String sample,
) async {
  final editor = _rect(_ofType<flapp.CommonCodeEditor>());
  final code = _code;
  final firstLine = Rect.fromLTWH(
    editor.left + 100,
    editor.top + code.innerPadding!.top,
    math.min(420, editor.width - 120),
    code.textStyle!.fontSize! * 1.5,
  );
  _remember('$sample-text-pixel-region', firstLine);
  final topLeft = boundary.globalToLocal(firstLine.topLeft) * _pixelRatio;
  final bottomRight =
      boundary.globalToLocal(firstLine.bottomRight) * _pixelRatio;
  final background = code.editorTheme!['root']!.backgroundColor;
  final colors = code.editorTheme!.values
      .map((style) => style.color)
      .whereType<Color>()
      .where((color) => color != background && color.a > .9)
      .map(
        (color) => (
          (color.r * 255).round(),
          (color.g * 255).round(),
          (color.b * 255).round(),
        ),
      )
      .toSet();
  final rgba = (await image.toByteData(
    format: graphics.ImageByteFormat.rawRgba,
  ))!;
  var ink = 0;
  final columns = <int>{};
  for (var y = topLeft.dy.ceil(); y < bottomRight.dy.floor(); y++) {
    for (var x = topLeft.dx.ceil(); x < bottomRight.dx.floor(); x++) {
      final offset = (y * image.width + x) * 4;
      final r = rgba.getUint8(offset);
      final g = rgba.getUint8(offset + 1);
      final b = rgba.getUint8(offset + 2);
      if (colors.any(
        (color) =>
            (r - color.$1).abs() + (g - color.$2).abs() + (b - color.$3).abs() <
            18,
      )) {
        ink++;
        columns.add(x);
      }
    }
  }
  _geometry['$sample-text-pixels'] = [
    ink.toDouble(),
    columns.length.toDouble(),
  ];
  _require(
    ink > 40 && columns.length > 20,
    '$sample-first-line-has-rendered-text-pixels',
  );
}

Future<void> _capture(String name, {String? editorSample}) async {
  final boundary =
      _captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: _pixelRatio);
  try {
    if (editorSample != null) {
      await _checkEditorInk(image, boundary, editorSample);
    }
    final data = await image.toByteData(format: graphics.ImageByteFormat.png);
    await File(p.join(_output.path, '$name.png')).writeAsBytes(
      data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      flush: true,
    );
    _captures.add('$name.png');
  } finally {
    image.dispose();
  }
}

Future<Color?> _pickColor() async {
  final result = await _presentation.pickColor(
    _ofType<flapp.CommonCodeEditor>(),
    initialColor: _selectedColor,
  );
  if (result != null) _selectedColor = result;
  return result;
}

void _changeColor(Color rgb, double alpha) {
  (_ofType<flapp.HexColorField>().widget as flapp.HexColorField).onChanged(rgb);
  (_ofType<ui.Slider>().widget as ui.Slider).onChanged!(alpha);
}

void _checkColor(String sample, Color rgb, double alpha) {
  final dialog = _ofType<ui.AlertDialog>();
  final field =
      _ofType<flapp.HexColorField>(dialog).widget as flapp.HexColorField;
  final slider = _ofType<ui.Slider>(dialog).widget as ui.Slider;
  _remember('$sample-dialog', _rect(dialog));
  _remember('$sample-alpha-slider', _rect(_ofType<ui.Slider>(dialog)));
  _require(field.color == rgb, '$sample-rgb-draft-is-visible');
  _require(
    (slider.value - alpha).abs() < .00001 &&
        _text(dialog).contains('${(alpha * 100).round()}%'),
    '$sample-alpha-draft-is-visible',
  );
  _require(
    _elements(dialog).any(
      (element) =>
          element.widget is Semantics &&
          (element.widget as Semantics).properties.label ==
              flapp.FlappLocalizations.of(dialog).opacity,
    ),
    '$sample-alpha-has-accessible-label',
  );
}

void _finishColor({required bool confirm}) {
  final dialog = _ofType<ui.AlertDialog>();
  final labels = ui.UiLocalizations.of(dialog);
  final text = confirm ? labels.submit : labels.cancel;
  final action = (dialog.widget as ui.AlertDialog).actions!
      .whereType<ui.TextButton>()
      .singleWhere((button) => (button.child as Text).data == text);
  action.onPressed!();
}

Widget _app() => ValueListenableBuilder<ui.LiquidGlassQuality?>(
  valueListenable: _glass,
  builder: (context, quality, _) => TestApp(
    liquidGlass: quality,
    navigatorKey: _navigatorKey,
    theme: appui.buildAppTheme().copyWith(platform: TargetPlatform.windows),
    locale: const Locale('zh'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: appLocalizationsDelegates,
    scrollBehavior: const ui.BaseScrollBehavior(),
    builder: (context, child) => ValueListenableBuilder<double>(
      valueListenable: _textScale,
      child: child,
      builder: (context, scale, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: flapp.StatusManager(child: child!),
      ),
    ),
    home: const TestPage(
      child: Column(
        children: [
          appui.WindowHeader(),
          Expanded(child: DynamicSubscriptionScriptPage(script: _script)),
        ],
      ),
    ),
  ),
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _output = Directory(Platform.environment['FLSTEAMLUA_VISUAL_OUTPUT']!);
  await _output.create(recursive: true);
  HttpOverrides.global = _OfflineOverrides();
  FlutterError.onError = (details) => _errors.add(details.toString());
  graphics.PlatformDispatcher.instance.onError = (error, stack) {
    _errors.add('$error\n$stack');
    return true;
  };
  final deadline = Timer(const Duration(seconds: 30), () => exit(124));
  var code = 0;
  try {
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(1280, 850),
        center: false,
        titleBarStyle: TitleBarStyle.hidden,
        windowButtonVisibility: false,
      ),
    );
    await windowManager.setPosition(const Offset(-2400, -1800));
    await windowManager.setSkipTaskbar(true);
    runApp(RepaintBoundary(key: _captureKey, child: _app()));
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
    await _frame(600);
    _checkEditor('wide');
    await _capture('01-editor-wide', editorSample: 'wide');

    await prepareStartupGlass();
    _glass.value = ui.LiquidGlassQuality.standard;
    await _frame(650);
    _checkSaveGlass('glass-disabled', enabled: false);
    await _capture('06-editor-glass-disabled');
    _document.replaceRange(0, 0, '// Edited locally.\n');
    await _frame(150);
    _checkSaveGlass('glass-enabled', enabled: true);
    await _capture('07-editor-glass-enabled');
    _document.text = _script;
    _glass.value = null;
    await _frame(450);

    final guide = showEditorDevelopmentGuide(
      _ofType<flapp.CommonCodeEditor>(),
      kind: EditorGuideKind.subscriptionUrl,
    );
    await _waitFor(
      () => _hasKey('editor-development-guide-scroll'),
      'bundled-development-guide-loads',
    );
    await _frame(450);
    final document = _keyed('editor-development-guide-scroll');
    final rendered = _text(document);
    _require(
      _elements(document)
              .any((element) => element.widget is flapp.FlappMarkdown) &&
          rendered.contains('密钥订阅动态地址脚本') &&
          rendered.contains('最小示例') &&
          rendered.contains('async function download(ctx)'),
      'guide-renders-heading-and-source-example-as-markdown',
    );
    _require(
      !rendered.contains('```') &&
          !rendered.contains('`download(ctx)`') &&
          !rendered.contains('**DepotID**') &&
          !RegExp(r'^#{1,6}\s', multiLine: true).hasMatch(rendered),
      'guide-hides-markdown-delimiters',
    );
    _remember('guide-scroll', _rect(document));
    await _capture('02-editor-development-guide');
    _navigatorKey.currentState!.pop();
    await guide;
    await _frame(450);
    _require(_document.text == _script, 'guide-keeps-editor-document');

    final confirmation = _pickColor();
    await _waitFor(
      () => _elements().any((element) => element.widget is ui.Slider),
      'color-dialog-opens',
    );
    await _frame(450);
    _checkColor('initial-color', _initialColor.withValues(alpha: 1), .4);
    _changeColor(_confirmedRgb, .35);
    await _frame();
    _checkColor('confirmation-draft', _confirmedRgb, .35);
    _require(
      _selectedColor == _initialColor,
      'pending-confirmation-keeps-previous-color',
    );
    await _capture('03-editor-color-alpha-confirm');
    _finishColor(confirm: true);
    final confirmed = await confirmation;
    _require(
      confirmed == _confirmedRgb.withValues(alpha: .35) &&
          _selectedColor == confirmed,
      'confirmation-returns-rgb-and-alpha',
    );
    await _frame(450);

    final cancellation = _pickColor();
    await _waitFor(
      () => _elements().any((element) => element.widget is ui.Slider),
      'confirmed-color-can-be-reopened',
    );
    await _frame(450);
    _checkColor('reopened-color', _confirmedRgb, .35);
    _changeColor(_cancelledRgb, .85);
    await _frame();
    _checkColor('cancelled-draft', _cancelledRgb, .85);
    _require(
      _selectedColor == confirmed,
      'pending-cancellation-keeps-confirmed-color',
    );
    await _capture('04-editor-color-alpha-cancel');
    _finishColor(confirm: false);
    _require(await cancellation == null, 'cancellation-returns-no-color');
    _require(
      _selectedColor == confirmed,
      'cancellation-retains-confirmed-color',
    );
    await _frame(450);

    final editor = _ofType<flapp.CommonCodeEditor>();
    final menus = _document.menuItems(editor, enabled: true);
    menus
        .singleWhere((item) => item.label == editor.l10n.editorFontSize)
        .subItems
        .last
        .onPressed!();
    menus
        .singleWhere((item) => item.label == editor.l10n.editorLineWrap)
        .onPressed!();
    _textScale.value = 1.5;
    await windowManager.setSize(const Size(760, 560));
    await _frame(650);
    _checkEditor('narrow-large-text');
    _require(
      _code.textStyle!.fontSize == 18 && _code.lineWrap,
      'narrow-editor-uses-large-font-and-line-wrap',
    );
    await _capture(
      '05-editor-narrow-large-text',
      editorSample: 'narrow-large-text',
    );
    _require(
      _document.text == _script,
      'presentation-flows-keep-editor-document',
    );
    _require(_networkAttempts.isEmpty, 'fixture-performs-no-network-requests');
    _require(_errors.isEmpty, 'no-render-errors');
  } catch (error, stack) {
    _errors.add('$error\n$stack');
    code = 1;
  } finally {
    runApp(const SizedBox.shrink());
    await _frame(40);
    _textScale.dispose();
    _glass.dispose();
    if (_errors.isNotEmpty || _assertions.containsValue(false)) code = 1;
    await File(p.join(_output.path, 'render-result.json')).writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'exit': code,
        'assertions': _assertions,
        'captures': _captures,
        'errors': _errors,
        'geometry': _geometry,
        'selectedColor': _selectedColor.toARGB32(),
        'networkAttempts': _networkAttempts,
        'network': false,
        'steamIpc': false,
        'inputInjection': false,
        'limitations': [
          'Production page and presentation callbacks run with bundled Markdown and an unexecuted script; no LSP server, real hover, desktop input, or network.',
        ],
      }),
      encoding: utf8,
      flush: true,
    );
    deadline.cancel();
    exit(code);
  }
}
