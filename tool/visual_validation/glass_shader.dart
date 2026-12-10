import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as graphics;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:window_manager/window_manager.dart';
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;

import '../../test/helpers/prism_test_app.dart';

final _captureKey = GlobalKey();
final _errors = <String>[];
final _captures = <String>[];
final _assertions = <String, bool>{};
late Directory _output;

const _colors = [
  Color(0xFFEF476F),
  Color(0xFFFF9F1C),
  Color(0xFFFFD166),
  Color(0xFF06D6A0),
  Color(0xFF118AB2),
  Color(0xFF4361EE),
  Color(0xFF9B5DE5),
  Color(0xFFF15BB5),
];

Widget _app(ui.LiquidGlassQuality? quality) => TestApp(
  liquidGlass: quality,
  locale: const Locale('en'),
  disableThemeTransition: true,
  theme: appui.buildAppTheme(),
  home: Builder(
    builder: (context) {
      final scheme = ui.Theme.of(context).colorScheme;
      final regular = ui.LiquidGlassStyle.regular(scheme);
      final menu = ui.LiquidGlassStyle.menu(scheme);
      final pill = ui.LiquidGlassStyle.pill(scheme);
      final lens = ui.LiquidGlassStyle.lens(scheme);
      return DefaultTextStyle(
        style: const TextStyle(
          color: Color(0xFF172033),
          fontFamily: 'Segoe UI',
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Color(0xFFF3F5FA)),
            ..._backgroundPattern(),
            const Positioned(
              left: 48,
              top: 30,
              child: Text(
                'LIQUID GLASS   /   OPTICAL + OUTLINE FIXTURE',
                style: TextStyle(
                  color: Color(0xFF172033),
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2,
                ),
              ),
            ),
            Positioned(
              left: 54,
              top: 118,
              width: 300,
              height: 190,
              child: _panel(
                regular,
                'REGULAR',
                'Saturation and rim',
                'Behind the pane: 06D6A0 / 4361EE',
              ),
            ),
            Positioned(
              left: 390,
              top: 118,
              width: 300,
              height: 190,
              child: _panel(
                menu,
                'MENU',
                'Haze and tint',
                'Behind the pane: FF9F1C / 9B5DE5',
              ),
            ),
            Positioned(
              left: 730,
              top: 132,
              width: 310,
              height: 92,
              child: ui.LiquidGlass(
                style: pill,
                glow: ui.LiquidGlassGlow.none,
                child: const Center(
                  child: Text(
                    'PILL   •   HAZE + HAIRLINE',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 752,
              top: 270,
              width: 168,
              height: 168,
              child: ui.LiquidGlass(
                style: lens,
                glow: ui.LiquidGlassGlow.none,
                child: const Center(
                  child: Text(
                    'LENS\nDISPERSION',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 956,
              top: 258,
              width: 172,
              height: 172,
              child: ui.LiquidGlass(
                style: lens,
                glow: ui.LiquidGlassGlow.none,
                clipper: const _StarClipper(),
                child: const Center(
                  child: Text(
                    'STAR\nOUTLINE',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 392,
              top: 360,
              width: 260,
              height: 176,
              child: ui.LiquidGlass(
                style: regular,
                glow: ui.LiquidGlassGlow.none,
                clipper: const _DiamondClipper(),
                child: const Center(
                  child: Text(
                    'DIAMOND\nPROFILE',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 54,
              top: 372,
              width: 300,
              height: 92,
              child: ui.GooSurface(
                glass: pill,
                color: const Color(0xAFFFFFFF),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    ui.GooPane(
                      child: SizedBox(
                        width: 82,
                        height: 54,
                        child: Center(child: Text('GOO A')),
                      ),
                    ),
                    ui.GooPane(
                      child: SizedBox(
                        width: 82,
                        height: 54,
                        child: Center(child: Text('GOO B')),
                      ),
                    ),
                    ui.GooPane(
                      child: SizedBox(
                        width: 82,
                        height: 54,
                        child: Center(child: Text('GOO C')),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const Positioned(
              left: 55,
              top: 500,
              child: Text(
                'Same coordinates and content in each capture',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      );
    },
  ),
);

Widget _panel(
  ui.LiquidGlassStyle style,
  String title,
  String subtitle,
  String detail,
) => ui.LiquidGlass(
  style: style,
  glow: ui.LiquidGlassGlow.none,
  borderRadius: BorderRadius.circular(26),
  child: Padding(
    padding: const EdgeInsets.all(22),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
        ),
        Text(subtitle, style: const TextStyle(fontSize: 16)),
        Text(
          detail,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
        ),
      ],
    ),
  ),
);

List<Widget> _backgroundPattern() => [
  for (var index = 0; index < 32; index++)
    Positioned(
      left: index * 42.0,
      top: 86,
      bottom: 116,
      width: 25 + index % 3 * 7.0,
      child: ColoredBox(color: _colors[index % _colors.length]),
    ),
  for (var index = 0; index < 9; index++)
    Positioned(
      left: 0,
      right: 0,
      top: 112 + index * 49.0,
      height: 3,
      child: ColoredBox(
        color: index.isEven ? const Color(0xC0000000) : const Color(0xC0FFFFFF),
      ),
    ),
  for (var index = 0; index < 8; index++)
    Positioned(
      left: 68 + index * 143.0,
      top: 555,
      child: Text(
        'COLOR ${index + 1}',
        style: const TextStyle(
          color: Color(0xFF172033),
          fontSize: 18,
          fontWeight: FontWeight.w800,
        ),
      ),
    ),
];

Future<void> _settle() async {
  await Future<void>.delayed(const Duration(seconds: 2));
  WidgetsBinding.instance.scheduleFrame();
  await WidgetsBinding.instance.endOfFrame;
  await Future<void>.delayed(const Duration(milliseconds: 120));
}

Future<void> _capture(String name) async {
  final boundary =
      _captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 1.25);
  try {
    final bytes = await image.toByteData(format: graphics.ImageByteFormat.png);
    await File(p.join(_output.path, '$name.png')).writeAsBytes(
      bytes!.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
    );
    _captures.add('$name.png');
  } finally {
    image.dispose();
  }
}

Future<void> _renderMode(String name, ui.LiquidGlassQuality? quality) async {
  runApp(RepaintBoundary(key: _captureKey, child: _app(quality)));
  await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
  await _settle();
  await _capture(name);
  _assertions['$name-captured'] = _captures.contains('$name.png');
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
  final deadline = Timer(const Duration(seconds: 70), () => exit(124));
  var code = 0;
  try {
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
    await _renderMode('00-glass-ultra', ui.LiquidGlassQuality.ultra);
    await _renderMode('01-glass-standard', ui.LiquidGlassQuality.standard);
    await _renderMode('02-glass-disabled', null);
    _assertions['no-render-errors'] = _errors.isEmpty;
  } catch (error, stack) {
    _errors.add('$error\n$stack');
    code = 1;
  } finally {
    runApp(const SizedBox.shrink());
    await WidgetsBinding.instance.endOfFrame;
    if (_errors.isNotEmpty || _assertions.containsValue(false)) code = 1;
    await File(p.join(_output.path, 'render-result.json')).writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'exit': code,
        'assertions': _assertions,
        'captures': _captures,
        'errors': _errors,
        'shaderFiltersSupported': graphics.ImageFilter.isShaderFilterSupported,
        'network': false,
        'steamIpc': false,
        'inputInjection': false,
        'limitations': [
          'Captures use the production Prism LiquidGlass and GooSurface components over a fixed vivid stripe and text backdrop.',
          'Each mode uses the same logical positions and content; output images are 1.25 physical pixels per logical pixel.',
          'The disabled capture shows the same widgets with the Prism glass host disabled; it is a backdrop reference, not a fallback-quality baseline.',
        ],
      }),
      encoding: utf8,
      flush: true,
    );
    deadline.cancel();
    exit(code);
  }
}

class _StarClipper extends CustomClipper<Path> {
  const _StarClipper();

  @override
  Path getClip(Size size) => _polygon(size, points: 10, innerRatio: 0.48);

  @override
  bool shouldReclip(_StarClipper oldClipper) => false;
}

class _DiamondClipper extends CustomClipper<Path> {
  const _DiamondClipper();

  @override
  Path getClip(Size size) => Path()
    ..moveTo(size.width / 2, 0)
    ..lineTo(size.width, size.height / 2)
    ..lineTo(size.width / 2, size.height)
    ..lineTo(0, size.height / 2)
    ..close();

  @override
  bool shouldReclip(_DiamondClipper oldClipper) => false;
}

Path _polygon(Size size, {required int points, required double innerRatio}) {
  final center = size.center(Offset.zero);
  final radius = size.shortestSide * 0.49;
  final path = Path();
  for (var index = 0; index < points * 2; index++) {
    final turn = -math.pi / 2 + index * math.pi / points;
    final distance = radius * (index.isEven ? 1 : innerRatio);
    final point = center + Offset(math.cos(turn), math.sin(turn)) * distance;
    if (index == 0) {
      path.moveTo(point.dx, point.dy);
    } else {
      path.lineTo(point.dx, point.dy);
    }
  }
  return path..close();
}
