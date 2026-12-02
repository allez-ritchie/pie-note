import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// SVG 的自然尺寸（逻辑像素）。
@immutable
class SvgDimensions {
  const SvgDimensions(this.width, this.height);

  final double width;
  final double height;

  @override
  bool operator ==(Object other) =>
      other is SvgDimensions && other.width == width && other.height == height;

  @override
  int get hashCode => Object.hash(width, height);

  @override
  String toString() => 'SvgDimensions($width x $height)';
}

/// 从 `<svg>` 根节点解析自然尺寸。
///
/// - TikZJax 用 `pt`（1pt = 96/72 px），WaveDrom 用无单位像素；
/// - 优先使用 `width` / `height`，缺失时退回 `viewBox` 的宽高；
/// - 比例异常（0、负数、NaN、超大）时回退到 [fallback]。
SvgDimensions parseSvgDimensions(
  String svg, {
  SvgDimensions fallback = const SvgDimensions(360, 200),
}) {
  final root = RegExp(r'<svg\b[^>]*>', dotAll: true).firstMatch(svg)?.group(0);
  if (root == null) return fallback;

  double? width = _lengthAttribute(root, 'width');
  double? height = _lengthAttribute(root, 'height');
  final viewBox = _viewBox(root);

  // width/height 只给了一个时，用 viewBox 的比例补另一个。
  if (width != null && height == null && viewBox != null) {
    if (viewBox.width > 0) {
      height = width * viewBox.height / viewBox.width;
    }
  } else if (height != null && width == null && viewBox != null) {
    if (viewBox.height > 0) {
      width = height * viewBox.width / viewBox.height;
    }
  }
  width ??= viewBox?.width;
  height ??= viewBox?.height;

  if (!_validDimension(width) || !_validDimension(height)) return fallback;
  return SvgDimensions(width!, height!);
}

bool _validDimension(double? value) =>
    value != null && value.isFinite && value > 0 && value < 20000;

double? _lengthAttribute(String root, String name) {
  final match = RegExp(
    '${RegExp.escape(name)}'
    r'''\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  ).firstMatch(root);
  if (match == null) return null;
  return parseSvgLength(match.group(1)!);
}

double? parseSvgLength(String raw) {
  final match = RegExp(
    r'^\s*(-?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?)\s*([a-zA-Z%]*)\s*$',
  ).firstMatch(raw);
  if (match == null) return null;
  final value = double.tryParse(match.group(1)!);
  if (value == null) return null;
  switch (match.group(2)!.toLowerCase()) {
    case '':
    case 'px':
      return value;
    case 'pt':
      return value * 96 / 72;
    case 'pc':
      return value * 16;
    case 'mm':
      return value * 96 / 25.4;
    case 'cm':
      return value * 96 / 2.54;
    case 'in':
      return value * 96;
    default:
      // em / ex / % 依赖上下文，图表里几乎不会出现；按 px 兜底。
      return value;
  }
}

SvgDimensions? _viewBox(String root) {
  final match = RegExp(
    r'''viewBox\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  ).firstMatch(root);
  if (match == null) return null;
  final parts = match
      .group(1)!
      .trim()
      .split(RegExp(r'[\s,]+'))
      .map(double.tryParse)
      .toList();
  if (parts.length != 4) return null;
  final width = parts[2];
  final height = parts[3];
  if (!_validDimension(width) || !_validDimension(height)) return null;
  return SvgDimensions(width!, height!);
}

/// 读取 `assets/diagrams/fonts.css` 里的 `@font-face`，按字体族索引。
///
/// TikZJax 输出的是 `<text font-family="cmr10">` 这种文本节点；Flutter 侧要把
/// 用到的 Computer Modern 字体以 `@font-face` 形式注入 SVG，`full_svg_flutter`
/// 才会用 `FontLoader` 注册并绘制正确字形。
class FontFaceCatalog {
  FontFaceCatalog._();

  static final FontFaceCatalog instance = FontFaceCatalog._();

  Future<Map<String, String>>? _loading;
  Map<String, String>? _loaded;

  Future<Map<String, String>> load() {
    final loaded = _loaded;
    if (loaded != null) return Future.value(loaded);
    return _loading ??= _parse();
  }

  Future<Map<String, String>> _parse() async {
    final css = await rootBundle.loadString('assets/diagrams/fonts.css');
    final blocks = <String, String>{};
    final rule = RegExp(r'@font-face\s*\{[^}]*\}');
    final family = RegExp(r'font-family\s*:\s*([^;]+);');
    for (final match in rule.allMatches(css)) {
      final text = match.group(0)!;
      final familyMatch = family.firstMatch(text);
      if (familyMatch == null) continue;
      final name = _normalizeFamily(familyMatch.group(1)!);
      if (name.isEmpty) continue;
      blocks.update(name, (existing) => '$existing\n$text', ifAbsent: () => text);
    }
    _loaded = blocks;
    return blocks;
  }

  Future<String> cssFor(String svg) async {
    final catalog = await load();
    final families = svgFontFamilies(svg);
    if (families.isEmpty) return '';
    final selected = <String>[];
    for (final family in families) {
      final block = catalog[family.toLowerCase()];
      if (block != null) selected.add(block);
    }
    return selected.join('\n');
  }
}

String _normalizeFamily(String raw) {
  var value = raw.trim();
  while (value.length >= 2 &&
      ((value.startsWith('"') && value.endsWith('"')) ||
          (value.startsWith("'") && value.endsWith("'")))) {
    value = value.substring(1, value.length - 1).trim();
  }
  return value.toLowerCase();
}

/// 收集 SVG 里引用的 font-family（属性写法）。
Set<String> svgFontFamilies(String svg) {
  final result = <String>{};
  final pattern = RegExp(
    r'''font-family\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  );
  for (final match in pattern.allMatches(svg)) {
    for (final part in match.group(1)!.split(',')) {
      final family = _normalizeFamily(part);
      if (family.isNotEmpty) result.add(family);
    }
  }
  return result;
}

/// 把 `@font-face` 注入 SVG 根节点之后。
String injectSvgFontFaces(String svg, String fontFaceCss) {
  final css = fontFaceCss.trim();
  if (css.isEmpty) return svg;
  final style = '<style type="text/css">$css</style>';
  return svg.replaceFirstMapped(RegExp(r'<svg\b[^>]*>'), (match) {
    return '${match.group(0)}$style';
  });
}

/// 把 TikZ SVG 里的纯黑 / 纯白替换成主题前景 / 背景色。
///
/// TikZJax 输出固定为黑线黑字，在深色主题下会完全看不见。只改 `fill` /
/// `stroke` 等属性里的**纯黑纯白**，`red` / `blue` 等用户显式指定的颜色保持
/// 原样。WaveDrom 不需要这一步：它自带深色皮肤。
String recolorTikzSvg(
  String svg, {
  required Color foreground,
  required Color background,
}) {
  final fg = colorToSvgHex(foreground);
  final bg = colorToSvgHex(background);
  final pattern = RegExp(
    r'''(fill|stroke|stop-color|color)\s*=\s*(["'])(#000000|#000|black|#ffffff|#fff|white)\2''',
    caseSensitive: false,
  );
  return svg.replaceAllMapped(pattern, (match) {
    final value = match.group(3)!.toLowerCase();
    final isBlack =
        value == 'black' || value == '#000' || value == '#000000';
    return '${match.group(1)}=${match.group(2)}${isBlack ? fg : bg}${match.group(2)}';
  });
}

/// `#RRGGBB`（忽略 alpha）。
String colorToSvgHex(Color color) {
  final rgb = color.toARGB32() & 0x00FFFFFF;
  return '#${rgb.toRadixString(16).padLeft(6, '0')}';
}

/// 把 WaveDrom / TikZ 图表的背景替换成主题背景色。
///
/// 两边的背景来源不同，要分别处理：
///
/// - **WaveDrom** 在 `wavedrom.min.js` 里把画布底色**硬编码**成
///   `style="stroke:none;fill:white"` 的 `<rect>`（见 `fill:white`），深色皮肤
///   只把文字改成白色，于是深色主题下会变成「白底白字」，整块不可读；
/// - **TikZJax** 默认没有背景（透明），深色主题下反色后黑线变浅色即可，无需改。
///
/// 因此这里只处理 WaveDrom 的底色矩形：把第一个 `fill:white` / `fill:#fff` /
/// `fill:white` 的 `rect` 底色换成 [background]，其余元素不动（波形里的白色
/// 填充块等仍保持原样，避免破坏图例语义）。
String recolorWaveDromBackground(String svg, {required Color background}) {
  final bg = colorToSvgHex(background);
  final pattern = RegExp(
    r'''(<rect\b[^>]*?style\s*=\s*)(["'])([^"']*\bfill\s*:\s*(?:white|#fff(?:fff)?)\b[^"']*)\2''',
    caseSensitive: false,
  );
  var replaced = false;
  return svg.replaceAllMapped(pattern, (match) {
    // 只改第一个：WaveDrom 的画布底色永远是第一个 rect。
    if (replaced) return match.group(0)!;
    replaced = true;
    final style = match
        .group(3)!
        .replaceAll(
          RegExp(
            r'fill\s*:\s*(?:white|#fff(?:fff)?)',
            caseSensitive: false,
          ),
          'fill:$bg',
        );
    return '${match.group(1)}${match.group(2)}$style${match.group(2)}';
  });
}

/// 把自然尺寸等比压进 [maxWidth]；缩得比 [minScale] 还小就返回 [minScale]，
/// 由调用方改为横向滚动，避免字小到不可读。
double diagramScaleForWidth(
  double naturalWidth,
  double maxWidth, {
  double minScale = 0.55,
}) {
  if (!maxWidth.isFinite || maxWidth <= 0 || naturalWidth <= 0) return 1;
  final fit = maxWidth / naturalWidth;
  if (fit >= 1) return 1;
  return math.max(minScale, fit);
}
