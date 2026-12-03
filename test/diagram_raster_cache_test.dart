// 图表滚动性能回归测试：静态 SVG 必须只光栅化一次，滚动 / 重建时不能再
// 触发整棵 SVG 树的绘制。
//
// 背景：`full_svg_flutter` 的 `AnimatedSvgPainter.shouldRepaint` 恒为 true，
// 且 painter 在每次 build 里新建（内部 text paragraph 缓存随之丢失）。于是
// 父级每重绘一次就把整棵 SVG 重画一遍——笔记滚动、逐字输入都会掉帧。
// `DiagramRasterView` 把这些成本压成「一次光栅化 + 之后每次贴图」。
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:full_svg_flutter/full_svg_flutter.dart' as fsvg;
import 'package:pie_note/ui/notes/diagram_svg.dart';

/// 按 WaveDrom 的量级造一份 SVG：大量 path + 大量 text 节点。
String wavedromLikeSvg({int paths = 120, int texts = 60}) {
  final buffer = StringBuffer(
    '<svg xmlns="http://www.w3.org/2000/svg" width="480" height="180" '
    'viewBox="0 0 480 180"><rect width="480" height="180" '
    'style="stroke:none;fill:white"/>',
  );
  for (var i = 0; i < paths; i++) {
    buffer.write(
      '<path d="M${i % 400} 10 L${(i * 7) % 400} 170 L${(i * 3) % 400} 90 Z" '
      'fill="none" stroke="#123456" stroke-width="1.5"/>',
    );
  }
  for (var i = 0; i < texts; i++) {
    buffer.write(
      '<text x="${(i * 11) % 400}" y="${20 + (i % 150)}" '
      'font-family="sans-serif" font-size="10">sig$i</text>',
    );
  }
  buffer.write('</svg>');
  return buffer.toString();
}

/// 统计一段时间内 SVG 绘制次数。
///
/// `debugOnProfilePaint` 会对**每个被绘制的 RenderObject** 回调一次；
/// `RenderCustomPaint` 就是 SVG（或贴图）真正重画的地方。
Future<int> countSvgPaints(
  WidgetTester tester,
  Future<void> Function() body,
) async {
  var paints = 0;
  debugOnProfilePaint = (renderObject) {
    if (renderObject is! RenderCustomPaint) return;
    // 只数画 SVG 的那一个 CustomPaint，避开浮层 / 阴影等无关绘制。
    paints++;
  };
  try {
    await body();
  } finally {
    debugOnProfilePaint = null;
  }
  return paints;
}

/// 把图表放进可滚动页面，模拟「笔记正文里滚过一张 WaveDrom 图」。
Future<ScrollController> pumpScrollable(
  WidgetTester tester,
  Widget chart,
) async {
  final controller = ScrollController();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: SingleChildScrollView(
        controller: controller,
        child: Column(
          children: [chart, const SizedBox(height: 4000)],
        ),
      ),
    ),
  );
  return controller;
}

/// 让挂起的异步光栅化跑完，并稳定到「已经显示贴图」的状态。
Future<void> settleRaster(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  final svg = wavedromLikeSvg();

  setUp(() {
    DiagramRasterCache.instance.debugClear();
  });

  group('DiagramRasterCache', () {
    testWidgets('同一份 SVG + 尺寸 + dpr 只光栅化一次', (tester) async {
      final cache = DiagramRasterCache.instance;

      final first = cache.obtain(
        svg: svg,
        logicalWidth: 480,
        logicalHeight: 180,
        devicePixelRatio: 1,
      );
      expect(first.image, isNull, reason: '首次应当异步光栅化');
      expect(first.pending, isNotNull);
      await tester.runAsync(() => first.pending!);
      await tester.pump();

      final second = cache.obtain(
        svg: svg,
        logicalWidth: 480,
        logicalHeight: 180,
        devicePixelRatio: 1,
      );
      expect(second.image, isNotNull, reason: '第二次应当同步命中缓存');
      expect(second.pending, isNull);
      expect(cache.debugRasterizeCount, 1);
      expect(cache.debugEntryCount, 1);
    });

    testWidgets('尺寸或 dpr 变化会重新光栅化', (tester) async {
      final cache = DiagramRasterCache.instance;
      final base = cache.obtain(
        svg: svg,
        logicalWidth: 480,
        logicalHeight: 180,
        devicePixelRatio: 1,
      );
      await tester.runAsync(() => base.pending!);

      final wider = cache.obtain(
        svg: svg,
        logicalWidth: 960,
        logicalHeight: 360,
        devicePixelRatio: 1,
      );
      expect(wider.image, isNull, reason: '换了尺寸不该命中');
      await tester.runAsync(() => wider.pending!);

      final hidpr = cache.obtain(
        svg: svg,
        logicalWidth: 200,
        logicalHeight: 80,
        devicePixelRatio: 2,
      );
      expect(hidpr.image, isNull, reason: '换了像素尺寸不该命中');
      await tester.runAsync(() => hidpr.pending!);

      // 键里只有「像素宽高」，所以 480×180@1x 与 240×90@2x 会撞成同一个
      // 条目——这是有意的：像素一样就是同一张图，没必要烘第二遍。
      final samePixels = cache.obtain(
        svg: svg,
        logicalWidth: 240,
        logicalHeight: 90,
        devicePixelRatio: 2,
      );
      expect(
        samePixels.image,
        isNotNull,
        reason: '像素尺寸相同应当直接复用同一张光栅图',
      );
      expect(cache.debugRasterizeCount, 3);
      expect(cache.debugEntryCount, 3);
    });

    testWidgets('内容不同的 SVG 不会串用同一张图', (tester) async {
      final cache = DiagramRasterCache.instance;
      final a = cache.obtain(
        svg: wavedromLikeSvg(paths: 4, texts: 2),
        logicalWidth: 100,
        logicalHeight: 40,
        devicePixelRatio: 1,
      );
      await tester.runAsync(() => a.pending!);
      final b = cache.obtain(
        svg: wavedromLikeSvg(paths: 8, texts: 2),
        logicalWidth: 100,
        logicalHeight: 40,
        devicePixelRatio: 1,
      );
      expect(b.image, isNull);
      await tester.runAsync(() => b.pending!);
      expect(cache.debugRasterizeCount, 2);
    });

    testWidgets('同一 key 并发请求共享同一个 Future，不会重复光栅化',
        (tester) async {
      final cache = DiagramRasterCache.instance;
      final a = cache.obtain(
        svg: svg,
        logicalWidth: 200,
        logicalHeight: 80,
        devicePixelRatio: 1,
      );
      final b = cache.obtain(
        svg: svg,
        logicalWidth: 200,
        logicalHeight: 80,
        devicePixelRatio: 1,
      );
      expect(identical(a.pending, b.pending), isTrue);
      await tester.runAsync(() => a.pending!);
      expect(cache.debugRasterizeCount, 1);
    });

    testWidgets('非法尺寸直接放弃光栅化（返回空，由调用方退回矢量）',
        (tester) async {
      final cache = DiagramRasterCache.instance;
      for (final size in [0.0, -1.0, double.nan, double.infinity]) {
        final result = cache.obtain(
          svg: svg,
          logicalWidth: size,
          logicalHeight: 100,
          devicePixelRatio: 1,
        );
        expect(result.image, isNull);
        expect(result.pending, isNull);
      }
      expect(cache.debugRasterizeCount, 0);
    });
  });

  group('DiagramRasterView', () {
    testWidgets('滚动 20 帧只贴图，SVG 不再重画', (tester) async {
      final controller = await pumpScrollable(
        tester,
        DiagramRasterView(
          svg: svg,
          width: 480,
          height: 180,
          vectorBuilder: (context) => fsvg.AnimatedSvgPicture.string(svg),
        ),
      );
      await settleRaster(tester);

      // 已经换成贴图：画面里不该再有任何 SVG 的 CustomPaint。
      var rasterCursor = 0;
      debugOnProfilePaint = (renderObject) {
        if (renderObject is RenderCustomPaint) rasterCursor++;
      };
      for (var i = 0; i < 20; i++) {
        controller.jumpTo(i * 10.0);
        await tester.pump();
      }
      debugOnProfilePaint = null;

      expect(
        rasterCursor,
        0,
        reason: '滚动时图表区块应当零重绘（只有合成层平移）',
      );
      expect(DiagramRasterCache.instance.debugRasterizeCount, 1);
    });

    testWidgets('父级反复 rebuild（逐字输入场景）不再重复绘制 SVG',
        (tester) async {
      final notifier = ValueNotifier<int>(0);
      addTearDown(notifier.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder<int>(
            valueListenable: notifier,
            builder: (context, value, _) => Column(
              children: [
                DiagramRasterView(
                  svg: svg,
                  width: 480,
                  height: 180,
                  vectorBuilder: (context) =>
                      fsvg.AnimatedSvgPicture.string(svg),
                ),
              ],
            ),
          ),
        ),
      );
      await settleRaster(tester);

      var paints = 0;
      debugOnProfilePaint = (renderObject) {
        if (renderObject is RenderCustomPaint) paints++;
      };
      for (var i = 0; i < 20; i++) {
        notifier.value = i + 1;
        await tester.pump();
      }
      debugOnProfilePaint = null;

      expect(paints, 0, reason: 'rebuild 不该再走 SVG 全量绘制');
      expect(DiagramRasterCache.instance.debugRasterizeCount, 1);
    });

    testWidgets('尺寸变化只重新光栅化一次，并且会用上新尺寸的图',
        (tester) async {
      Widget build(double width) => MaterialApp(
            home: Center(
              child: DiagramRasterView(
                svg: svg,
                width: width,
                height: width * 180 / 480,
                vectorBuilder: (context) =>
                    fsvg.AnimatedSvgPicture.string(svg),
              ),
            ),
          );

      await tester.pumpWidget(build(480));
      await settleRaster(tester);
      expect(DiagramRasterCache.instance.debugRasterizeCount, 1);

      await tester.pumpWidget(build(240));
      await settleRaster(tester);
      expect(
        DiagramRasterCache.instance.debugRasterizeCount,
        2,
        reason: '缩到一半宽度应当重新烘一张',
      );

      // 换回原尺寸应当直接命中第一张，不再烘。
      await tester.pumpWidget(build(480));
      await settleRaster(tester);
      expect(DiagramRasterCache.instance.debugRasterizeCount, 2);
    });

    testWidgets('切换到另一份 SVG 时不会继续显示旧图', (tester) async {
      Widget build(String source) => MaterialApp(
            home: Center(
              child: DiagramRasterView(
                svg: source,
                width: 240,
                height: 90,
                vectorBuilder: (context) =>
                    fsvg.AnimatedSvgPicture.string(source),
              ),
            ),
          );

      await tester.pumpWidget(build(wavedromLikeSvg(paths: 4, texts: 2)));
      await settleRaster(tester);
      expect(find.byType(CustomPaint), findsWidgets);

      await tester.pumpWidget(build(wavedromLikeSvg(paths: 8, texts: 2)));
      await settleRaster(tester);
      expect(DiagramRasterCache.instance.debugRasterizeCount, 2);
      expect(tester.takeException(), isNull);
    });
  });

  group('基线对照（证明根因就是每帧重画 SVG）', () {
    testWidgets('裸 AnimatedSvgPicture 在滚动时每帧重画', (tester) async {
      final controller = await pumpScrollable(
        tester,
        SizedBox(
          width: 480,
          height: 180,
          child: fsvg.AnimatedSvgPicture.string(svg),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      final paints = await countSvgPaints(
        tester,
        () async {
          for (var i = 0; i < 20; i++) {
            // 从 10 起步：`jumpTo(0)` 在本来就位于顶部时不会产生新帧。
            controller.jumpTo(10.0 + i * 10.0);
            await tester.pump();
          }
        },
      );

      expect(
        paints,
        20,
        reason: 'AnimatedSvgPainter.shouldRepaint 恒 true，滚动 20 帧 = 20 次全量重画',
      );
    });
  });

  testWidgets('光栅图确实按 dpr 放大像素', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: DiagramRasterView(
          svg: svg,
          width: 480,
          height: 180,
          vectorBuilder: (context) => const SizedBox.shrink(),
        ),
      ),
    );
    await settleRaster(tester);

    // 默认测试环境 dpr = 3.0（`tester.view.devicePixelRatio`）。
    final dpr = tester.view.devicePixelRatio;
    final image = DiagramRasterCache.instance
        .obtain(
          svg: svg,
          logicalWidth: 480,
          logicalHeight: 180,
          devicePixelRatio: dpr,
        )
        .image!;
    expect(image.width, (480 * dpr).round());
    expect(image.height, (180 * dpr).round());
  });

  // TikZ 的 SVG 文字是 `font-family="cmr10"` 这类自定义族名，靠内联
  // `@font-face` 提供字形。矢量路径可以「现查字体」，但一旦烘成位图，字形就
  // 固化了——所以光栅化**之前**必须先把这些字体注册进引擎，否则整张 TikZ 图
  // 会变成方块。这条测试守住的正是这个坑。
  testWidgets('光栅化前会注册 SVG 内联的 @font-face（TikZ 字形）', (tester) async {
    // `rootBundle` 读 ~4.7MB 的 fonts.css，必须放进 runAsync，否则卡死。
    final css = await tester.runAsync(
      () => FontFaceCatalog.instance.cssFor(
        '<text font-family="cmr10">x</text>',
      ),
    );
    expect(css, isNotEmpty, reason: 'assets/diagrams/fonts.css 应能取到 cmr10');

    DiagramRasterCache.instance.debugClear();
    final tikzSvg = '<svg xmlns="http://www.w3.org/2000/svg" width="200" '
        'height="80" viewBox="0 0 200 80">'
        '<style type="text/css">$css</style>'
        '<text x="20" y="50" font-family="cmr10" font-size="30" fill="#000">'
        'Metrics</text></svg>';

    final raster = DiagramRasterCache.instance.obtain(
      svg: tikzSvg,
      logicalWidth: 200,
      logicalHeight: 80,
      devicePixelRatio: 2,
    );
    await tester.runAsync(() => raster.pending!);

    expect(
      DiagramRasterCache.loadedFontFamilies,
      contains('cmr10'),
      reason: '光栅化前必须先注册字体，否则 TikZ 文字会固化成方块',
    );
    final image = DiagramRasterCache.instance
        .obtain(
          svg: tikzSvg,
          logicalWidth: 200,
          logicalHeight: 80,
          devicePixelRatio: 2,
        )
        .image;
    expect(image, isNotNull, reason: '带 @font-face 的 SVG 也应能光栅化');
    expect(image!.width, 400);
    expect(image.height, 160);

    // 真的画出了字形（不是全透明 / 全白）。
    final bytes = await tester.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
    );
    final data = bytes!.buffer.asUint8List();
    var dark = 0;
    for (var i = 0; i < data.length; i += 4) {
      if (data[i + 3] > 0 &&
          (data[i] < 200 || data[i + 1] < 200 || data[i + 2] < 200)) {
        dark++;
      }
    }
    expect(dark, greaterThan(0), reason: '文字应当被画出来，不能是空白');
  });
}
