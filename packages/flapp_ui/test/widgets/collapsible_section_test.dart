import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flapp_ui/collapsible_section.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

const _footerKey = ValueKey('following-content');

class _SectionFixture {
  _SectionFixture({
    this.sliver = false,
    this.count = 1,
    this.entryHeight = 320,
  });

  final bool sliver;
  final int count;
  final double entryHeight;
  final boundaryKey = GlobalKey();
  final scrollController = ScrollController();

  Finder get header => find.textContaining('Logs', findRichText: true);
  double bottom(WidgetTester tester) =>
      tester.getTopLeft(find.byKey(_footerKey)).dy;

  Widget _entry(BuildContext context, int index) => SizedBox(
    width: double.infinity,
    height: entryHeight,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xffff00ff),
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Padding(
          padding: EdgeInsets.all(10),
          child: Text(
            'Downloading keys\nValidating cache\nUpdating subscription',
          ),
        ),
      ),
    ),
  );

  Future<void> mount(WidgetTester tester) async {
    addTearDown(scrollController.dispose);
    await tester.binding.setSurfaceSize(const Size(400, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      TestApp(
        home: TestPage(
          color: Colors.white,
          child: RepaintBoundary(
            key: boundaryKey,
            child: sliver
                ? CustomScrollView(
                    controller: scrollController,
                    slivers: [
                      SliverCollapsibleSection(
                        label: 'Logs',
                        itemCount: count,
                        itemBuilder: _entry,
                      ),
                      const SliverToBoxAdapter(
                        child: SizedBox(key: _footerKey, height: 40),
                      ),
                    ],
                  )
                : SingleChildScrollView(
                    controller: scrollController,
                    child: Column(
                      children: [
                        CollapsibleSection(
                          label: 'Logs',
                          itemCount: count,
                          showCount: false,
                          itemBuilder: _entry,
                        ),
                        const SizedBox(key: _footerKey, height: 40),
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> toggle(WidgetTester tester) async {
    await tester.tap(header);
    await tester.pump();
  }

  Animation<double> get unfolding =>
      (find.byType(CollapsibleHeader).evaluate().single.widget
              as CollapsibleHeader)
          .unfold;

  Future<void> sampleUntil(WidgetTester tester, bool Function() reached) async {
    for (var frame = 0; frame < 40; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (reached()) return;
    }
    fail('The transition did not reach its target.');
  }

  Future<int> contentPixelsOverHeader(WidgetTester tester) async {
    final renderHeader = tester.renderObject<RenderBox>(
      find.ancestor(of: header, matching: find.byType(GestureDetector)).first,
    );
    final boundary =
        boundaryKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    final headerBottom = renderHeader
        .localToGlobal(Offset(0, renderHeader.size.height), ancestor: boundary)
        .dy
        .floor();
    final capture = await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      try {
        return (
          bytes: (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!,
          width: image.width,
        );
      } finally {
        image.dispose();
      }
    });
    final ByteData bytes = capture!.bytes;
    var count = 0;
    for (var y = 0; y < headerBottom; y++) {
      for (var x = 0; x < capture.width; x++) {
        final offset = (y * capture.width + x) * 4;
        final red = bytes.getUint8(offset);
        final green = bytes.getUint8(offset + 1);
        final blue = bytes.getUint8(offset + 2);
        if (red > 150 && blue > 150 && red - green > 60 && blue - green > 60) {
          count++;
        }
      }
    }
    return count;
  }
}

void main() {
  testWidgets('tall logs shrink the layout during the closing animation', (
    tester,
  ) async {
    final fixture = _SectionFixture();
    await fixture.mount(tester);
    final expandedBottom = fixture.bottom(tester);
    await fixture.toggle(tester);
    await fixture.sampleUntil(
      tester,
      () => fixture.bottom(tester) < expandedBottom - 1,
    );
    final earlyBottom = fixture.bottom(tester);
    expect(fixture.unfolding.isAnimating, isTrue);
    await tester.pump(const Duration(milliseconds: 16));
    expect(fixture.bottom(tester), lessThan(earlyBottom));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  for (final sliver in [false, true]) {
    final name = sliver ? 'sliver' : 'box';

    testWidgets('$name clips log pixels below the header during closing', (
      tester,
    ) async {
      final fixture = _SectionFixture(sliver: sliver);
      await fixture.mount(tester);
      expect(await fixture.contentPixelsOverHeader(tester), 0);
      await fixture.toggle(tester);
      for (final elapsed in [24, 40, 56]) {
        await tester.pump(Duration(milliseconds: elapsed));
        expect(
          await fixture.contentPixelsOverHeader(tester),
          0,
          reason: 'Moving log content must be clipped below its header.',
        );
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('$name finishes removing log height within one transition', (
      tester,
    ) async {
      final fixture = _SectionFixture(sliver: sliver);
      await fixture.mount(tester);
      await fixture.toggle(tester);
      await fixture.sampleUntil(tester, () => !fixture.unfolding.isAnimating);
      final closedBottom = fixture.bottom(tester);
      await tester.pumpAndSettle();
      expect(
        fixture.bottom(tester),
        closeTo(closedBottom, .1),
        reason: 'Closing must not leave a second empty-height animation.',
      );
      expect(closedBottom, lessThan(80));
      expect(tester.takeException(), isNull);
    });

    testWidgets('$name reverses closing smoothly when tapped again', (
      tester,
    ) async {
      final fixture = _SectionFixture(sliver: sliver);
      await fixture.mount(tester);
      final expandedBottom = fixture.bottom(tester);
      await fixture.toggle(tester);
      await fixture.sampleUntil(
        tester,
        () => fixture.bottom(tester) < expandedBottom - 1,
      );
      final reversingBottom = fixture.bottom(tester);
      expect(reversingBottom, lessThan(expandedBottom));
      expect(fixture.unfolding.isAnimating, isTrue);
      await fixture.toggle(tester);
      expect(fixture.bottom(tester), closeTo(reversingBottom, .1));
      await fixture.sampleUntil(
        tester,
        () => fixture.bottom(tester) > reversingBottom,
      );
      expect(await fixture.contentPixelsOverHeader(tester), 0);
      await tester.pumpAndSettle();
      expect(fixture.bottom(tester), closeTo(expandedBottom, .1));
      expect(tester.takeException(), isNull);
    });

    if (sliver) continue;

    testWidgets('$name retains long-list extent at the start of closing', (
      tester,
    ) async {
      final fixture = _SectionFixture(
        sliver: sliver,
        count: 80,
        entryHeight: 60,
      );
      await fixture.mount(tester);
      final initialExtent = fixture.scrollController.position.maxScrollExtent;
      expect(initialExtent, greaterThan(4000));
      await fixture.toggle(tester);
      await tester.pump();
      final firstExtent = fixture.scrollController.position.maxScrollExtent;
      expect(
        firstExtent,
        closeTo(initialExtent, .1),
        reason: 'Starting to close must retain the existing list height.',
      );
      final extents = <double>[];
      for (var frame = 0; frame < 40; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        extents.add(fixture.scrollController.position.maxScrollExtent);
        if (!tester.hasRunningAnimations) break;
      }
      expect(extents.any((value) => value < initialExtent), isTrue);
      expect(extents.last, lessThan(initialExtent));
      await tester.pumpAndSettle();
      expect(fixture.scrollController.position.maxScrollExtent, 0);
      expect(tester.takeException(), isNull);
    });
  }
}
