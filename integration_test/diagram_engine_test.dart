// 端到端验证：真实 WebView 里的 TikZJax / WaveDrom 引擎能否编译出 SVG。
//
// 这条链路只能在 Android / Windows 上跑：`flutter_inappwebview` 没有 Linux
// 实现，Linux 桌面端会退化成「源码 + 平台不支持提示」。在 Android 模拟器上：
//
//   adb reverse tcp:5055 tcp:5055        # 只有要连后端时才需要
//   flutter test integration_test/diagram_engine_test.dart -d emulator-5554
//
// 注意：这三条断言的是「引擎 + 字体 + 缓存」整条链路，改动 render.html、
// fonts.css、injectSvgFontFaces 或缓存版本号后都要重跑。
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:full_svg_flutter/full_svg_flutter.dart' as fsvg;
import 'package:integration_test/integration_test.dart';
import 'package:pie_note/ui/notes/diagram.dart';
import 'package:pie_note/ui/notes/diagram_renderer.dart';
import 'package:pie_note/ui/notes/diagram_svg.dart';

const String _waveDromSource = '''
{ signal: [
  { name: 'clk',  wave: 'p.....' },
  { name: 'data', wave: 'x345x4', data: ['a', 'b', 'c', 'd'] },
]}
''';

/// 只有文字、没有图形：墨迹全部来自 `<text>`，能直接判定 Computer Modern
/// 字体是否真的参与绘制（字体缺失时会画成空白或方块）。
const String _tikzTextSource = r'''
\begin{document}
\begin{tikzpicture}
\node at (0,0) {Hello 123};
\end{tikzpicture}
\end{document}
''';

/// 把 SVG 画到白底画布上，数「非白且不透明」的像素。字体注册是异步的，
/// 所以先多泵几帧再截图。
Future<int> _paintAndCountInk(
  WidgetTester tester,
  String svg,
  SvgDimensions natural,
) async {
  final key = GlobalKey();
  final traces = <String>[];
  final scale = natural.width < 120 ? 3.0 : 1.0;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.white,
        body: Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox(
              width: natural.width * scale,
              height: natural.height * scale,
              child: fsvg.AnimatedSvgPicture.string(
                svg,
                width: natural.width * scale,
                height: natural.height * scale,
                onTrace: (event) {
                  if (event.category == 'font') {
                    traces.add('${event.level.name}: ${event.message}');
                  }
                },
              ),
            ),
          ),
        ),
      ),
    ),
  );
  for (var i = 0; i < 16; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
  // ignore: avoid_print
  print('[font traces] $traces');

  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  late ui.Image image;
  await tester.runAsync(() async {
    image = await boundary.toImage();
  });
  final data = await tester.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
  );
  final rgba = data!.buffer.asUint8List();
  var ink = 0;
  for (var i = 0; i < rgba.length; i += 4) {
    if (rgba[i + 3] > 16 &&
        (rgba[i] < 200 || rgba[i + 1] < 200 || rgba[i + 2] < 200)) {
      ink++;
    }
  }
  // ignore: avoid_print
  print('[ink] $ink of ${image.width}x${image.height}');
  return ink;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('WaveDrom：源码编译成含 <text> 的 SVG，且真的画出墨迹', (tester) async {
    final svg = await DiagramRenderer.instance
        .render(DiagramKind.wavedrom, _waveDromSource, ThemeData.light());
    // ignore: avoid_print
    print('[wavedrom svg] ${svg.length} chars');

    expect(svg, contains('<svg'));
    expect(svg, contains('<text'));
    final natural = parseSvgDimensions(svg);
    expect(natural.width, greaterThan(0));
    expect(natural.height, greaterThan(0));

    final ink = await _paintAndCountInk(tester, svg, natural);
    expect(ink, greaterThan(500), reason: 'WaveDrom 没有画出波形');
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('TikZ：编译成 SVG，文字用注入的 Computer Modern 字体画出', (tester) async {
    final svg = await DiagramRenderer.instance
        .render(DiagramKind.tikz, _tikzTextSource, ThemeData.light());
    // ignore: avoid_print
    print('[tikz svg] ${svg.length} chars');

    expect(svg, contains('<svg'));
    // TikZ 的标签是 <text>，字体必须由 fonts.css 里的 @font-face 提供，
    // 否则中文 / 数学符号会变成空白或方块；渲染器也不该把它转成 <img>。
    expect(svg, contains('font-family'));
    expect(svg, isNot(contains('<img')));

    final natural = parseSvgDimensions(svg);
    final ink = await _paintAndCountInk(tester, svg, natural);
    expect(ink, greaterThan(300), reason: 'TikZ 的文字没有被绘制出来');
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('同一份源码第二次直接命中缓存（不再走 WebView 编译）', (tester) async {
    final first = await DiagramRenderer.instance
        .render(DiagramKind.tikz, _tikzTextSource, ThemeData.light());
    final watch = Stopwatch()..start();
    final second = await DiagramRenderer.instance
        .render(DiagramKind.tikz, _tikzTextSource, ThemeData.light());
    watch.stop();
    // ignore: avoid_print
    print('[cache replay] ${watch.elapsedMilliseconds}ms');

    expect(second, first);
    expect(watch.elapsedMilliseconds, lessThan(1500));
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('语法错误的源码不静默失败，错误里带原因', (tester) async {
    // 结果是通过平台通道（JS handler）回来的，回调跑在测试 zone 之外：
    // 必须用 runAsync 包住，否则异常会被当成「测试结束后才抛出的未捕获错误」。
    Object? caught;
    await tester.runAsync(() async {
      try {
        await DiagramRenderer.instance.render(
          DiagramKind.wavedrom,
          '{ this is not valid json',
          ThemeData.light(),
        );
      } catch (error) {
        caught = error;
      }
    });

    expect(caught, isA<DiagramRenderException>());
    expect((caught! as DiagramRenderException).message, contains('WaveDrom'));
  }, timeout: const Timeout(Duration(minutes: 5)));
}
