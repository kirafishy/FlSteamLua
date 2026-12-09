import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'package:prism_ui/liquid_glass.dart';

/// Completes the Windows glass pipeline before the first window frame.
///
/// Loading a FragmentProgram only queues the engine's pipeline compilation.
/// Two snapshots of the upstream pane cover its loading frame and shader frame;
/// awaiting the latter waits for rasterization and pipeline compilation.
Future<void> prepareStartupGlass() async {
  if (!ui.ImageFilter.isShaderFilterSupported) return;

  const size = Size(160, 96);
  final boundary = RenderRepaintBoundary();
  final view = RenderView(
    view: WidgetsBinding.instance.platformDispatcher.views.first,
    configuration: const ViewConfiguration(
      logicalConstraints: BoxConstraints.tightFor(width: 160, height: 96),
      physicalConstraints: BoxConstraints.tightFor(width: 160, height: 96),
    ),
    child: boundary,
  );
  final pipeline = PipelineOwner()..rootNode = view;
  final focus = FocusManager();
  final owner = BuildOwner(focusManager: focus);
  view.prepareInitialFrame();
  final root = RenderObjectToWidgetAdapter<RenderBox>(
    container: boundary,
    child: const Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: MediaQueryData(size: size),
        child: LiquidGlassScope(
          enabled: true,
          child: LiquidGlassHost(
            enabled: true,
            child: ColoredBox(
              color: Color(0xFFF4F4F4),
              child: Center(
                child: SizedBox(
                  width: 128,
                  height: 64,
                  child: LiquidGlass(
                    style: LiquidGlassStyle(tint: Color(0x8AFDFDFD)),
                    glow: LiquidGlassGlow.none,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  ).attachToRenderTree(owner);
  try {
    for (var pass = 0; pass < 2; pass++) {
      owner.buildScope(root);
      pipeline
        ..flushLayout()
        ..flushCompositingBits()
        ..flushPaint();
      final image = await boundary.toImage();
      image.dispose();
    }
  } finally {
    RenderObjectToWidgetAdapter<RenderBox>(container: boundary)
        .attachToRenderTree(owner, root);
    owner.buildScope(root);
    owner.finalizeTree();
    view.child = null;
    pipeline.rootNode = null;
    boundary.dispose();
    view.dispose();
    pipeline.dispose();
    focus.dispose();
  }
}
