import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pie_note/ui/notes/diagram_svg.dart';

void main() {
  group('SVG 尺寸解析', () {
    test('TikZ 的 pt 转逻辑像素', () {
      const svg =
          '<svg xmlns="http://www.w3.org/2000/svg" width="75pt" height="30pt" '
          'viewBox="0 0 75 30"></svg>';
      final size = parseSvgDimensions(svg);
      expect(size.width, closeTo(100, 0.001));
      expect(size.height, closeTo(40, 0.001));
    });

    test('WaveDrom 的无单位宽高按像素处理', () {
      const svg = '<svg width="480" height="90" viewBox="0 0 480 90"></svg>';
      final size = parseSvgDimensions(svg);
      expect(size, const SvgDimensions(480, 90));
    });

    test('缺少 width/height 时退回 viewBox', () {
      const svg = '<svg viewBox="-72 -72 144.9 144.9"></svg>';
      final size = parseSvgDimensions(svg);
      expect(size.width, closeTo(144.9, 0.001));
      expect(size.height, closeTo(144.9, 0.001));
    });

    test('只给 width 时按 viewBox 比例补 height', () {
      const svg =
          '<svg width="200" viewBox="0 0 400 100"></svg>';
      final size = parseSvgDimensions(svg);
      expect(size.width, 200);
      expect(size.height, 50);
    });

    test('非法尺寸回退默认值', () {
      const svg = '<svg width="0" height="-2"></svg>';
      final size = parseSvgDimensions(svg);
      expect(size.width, 360);
      expect(size.height, 200);
    });

    test('常见单位换算', () {
      expect(parseSvgLength('96px'), 96);
      expect(parseSvgLength('72pt'), closeTo(96, 0.001));
      expect(parseSvgLength('1in'), 96);
      expect(parseSvgLength('2.54cm'), closeTo(96, 0.001));
      expect(parseSvgLength('25.4mm'), closeTo(96, 0.001));
      expect(parseSvgLength('6pc'), 96);
      expect(parseSvgLength('abc'), isNull);
    });
  });

  group('字体注入', () {
    test('只收集实际引用到的字体族', () {
      const svg =
          '<svg><text font-family="cmr10">a</text>'
          '<text font-family="cmmi10, serif">b</text></svg>';
      expect(svgFontFamilies(svg), {'cmr10', 'cmmi10', 'serif'});
    });

    test('CSS 注入到 svg 根节点之后，空 CSS 不改动', () {
      const svg = '<svg width="10" height="10"></svg>';
      const css = '@font-face { font-family: cmr10; }';
      final injected = injectSvgFontFaces(svg, css);
      expect(injected, startsWith('<svg width="10" height="10"><style'));
      expect(injected, contains(css));
      expect(injectSvgFontFaces(svg, '   '), svg);
    });
  });

  group('TikZ 主题反色', () {
    test('只替换纯黑/纯白属性，保留用户颜色', () {
      const svg =
          '<svg><path stroke="#000" fill="black"/>'
          '<path stroke="#fff" fill="white"/>'
          '<path stroke="red" fill="none"/>'
          '<rect fill="#3498db"/></svg>';
      final result = recolorTikzSvg(
        svg,
        foreground: const Color(0xFFE6E6E6),
        background: const Color(0xFF202020),
      );
      expect(result, contains('stroke="#e6e6e6"'));
      expect(result, contains('fill="#e6e6e6"'));
      expect(result, contains('stroke="#202020"'));
      expect(result, contains('fill="#202020"'));
      expect(result, contains('stroke="red"'));
      expect(result, contains('fill="none"'));
      expect(result, contains('fill="#3498db"'));
    });

    test('颜色转 #RRGGBB', () {
      expect(colorToSvgHex(const Color(0xFF12AB34)), '#12ab34');
      expect(colorToSvgHex(const Color(0x8012AB34)), '#12ab34');
    });
  });

  test('按可用宽度缩放，最多缩到 0.55', () {
    expect(diagramScaleForWidth(300, 600), 1);
    expect(diagramScaleForWidth(600, 300), 0.55);
    expect(diagramScaleForWidth(6000, 300), 0.55);
    expect(diagramScaleForWidth(0, 300), 1);
  });

  group('WaveDrom 背景替换', () {
    test('只换第一个白色底矩形，保留其它白色填充', () {
      const svg =
          '<svg><g><rect width="320" height="60" '
          'style="stroke:none;fill:white"/></g>'
          '<rect width="10" height="10" style="stroke:none;fill:white"/>'
          '<path fill="white"/></svg>';
      final result = recolorWaveDromBackground(
        svg,
        background: const Color(0xFF202020),
      );
      expect(result, contains('style="stroke:none;fill:#202020"'));
      // 第二个 rect 与 path 保持不变
      expect(
        RegExp(r'fill:white').allMatches(result).length,
        1,
      );
      expect(result, contains('<path fill="white"/>'));
    });

    test('支持 #fff 与 #ffffff 写法', () {
      for (final variant in ['#fff', '#FFFFFF']) {
        final svg =
            '<svg><rect style="stroke:none;fill:$variant"/></svg>';
        final result = recolorWaveDromBackground(
          svg,
          background: const Color(0xFF123456),
        );
        expect(result, contains('fill:#123456'), reason: variant);
      }
    });

    test('没有白色底矩形时原样返回', () {
      const svg = '<svg><path stroke="#000"/></svg>';
      expect(
        recolorWaveDromBackground(svg, background: const Color(0xFF202020)),
        svg,
      );
    });
  });
}
