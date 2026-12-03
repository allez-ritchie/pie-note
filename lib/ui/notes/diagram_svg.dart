import 'dart:async';
import 'dart:convert' show base64;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:full_svg_flutter/full_svg_flutter.dart' as fsvg;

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

/// 光栅化时允许的最大像素边长，防止极端尺寸把显存打爆。
const int kDiagramRasterMaxEdge = 4096;

/// 光栅化时 P 图的总像素上限（约 16 百万像素 ≈ 64 MB RGBA）。
const int kDiagramRasterMaxPixels = 16384 * 1024;

/// 把一份 SVG 光栅化成 `ui.Image` 的缓存。
///
/// 为什么要光栅化：`full_svg_flutter` 的 `AnimatedSvgPainter.shouldRepaint`
/// 恒为 `true`，且 painter 在每次 `build` 里新建（`_RenderCache` 随之丢失），
/// 于是**父级每重绘一次就把整棵 SVG 树重画一遍、每个 text 节点重建一次
/// Paragraph**。笔记滚动 / 逐字输入都会触发父级重绘，WaveDrom 这类文本节点
/// 多的图就掉帧。把它烘成一张 `ui.Image` 之后，滚动与输入只剩一次贴图。
///
/// 缓存键是「SVG 内容 + 光栅尺寸 + 设备像素比」，所以主题切换（SVG 已被
/// `recolor*` 改色，内容不同）与窗口尺寸变化都会自然得到新条目。
class DiagramRasterCache {
  DiagramRasterCache._();

  static final DiagramRasterCache instance = DiagramRasterCache._();

  /// 内存上限，超出后按最近最少使用淘汰。
  static const int _maxEntries = 12;

  /// 正在光栅化的任务：同一份 (svg, w, h, dpr) 只烘一次。
  final Map<String, Future<void>> _inflight = <String, Future<void>>{};

  /// 已完成的图片，按插入顺序记录以便 LRU 淘汰（Dart 的 Map 保序）。
  final Map<String, ui.Image> _images = <String, ui.Image>{};

  /// 字体注册去重：Flutter 不允许注销字体，同一个族只注册一次。
  static final Set<String> _loadedFontFamilies = <String>{};
  static final Map<String, Future<void>> _fontLoading =
      <String, Future<void>>{};

  /// 已注册的字体族（测试与诊断用）。
  @visibleForTesting
  static Set<String> get loadedFontFamilies =>
      Set<String>.unmodifiable(_loadedFontFamilies);

  /// 缓存里当前有多少张图（测试与诊断用）。
  @visibleForTesting
  int get debugEntryCount => _images.length;

  /// 累计真正执行过多少次光栅化（测试与诊断用）。
  int _rasterizeCount = 0;

  /// 累计真正执行过多少次光栅化（测试与诊断用）。
  @visibleForTesting
  int get debugRasterizeCount => _rasterizeCount;

  /// 清空缓存（测试用；会释放已持有的 `ui.Image`）。
  @visibleForTesting
  void debugClear() {
    for (final image in _images.values) {
      image.dispose();
    }
    _images.clear();
    _inflight.clear();
    _loadedFontFamilies.clear();
    _fontLoading.clear();
    _rasterizeCount = 0;
  }

  /// 取一张 [logicalWidth] × [logicalHeight]（按 [devicePixelRatio]）的光栅图。
  ///
  /// 命中缓存时同步返回图片；未命中时 `image` 为 `null`，同时给出一个
  /// [DiagramRaster.pending] Future——调用方 `await` 它之后再 `setState`
  /// 取图即可。这样 `build` 保持纯函数，不会在 build 中 `setState`；
  /// 同一个 key 被多个 widget 同时请求时也只是共享同一个 Future，
  /// 不会出现「后注册的回调丢了、谁都不刷新」的问题。
  DiagramRaster obtain({
    required String svg,
    required double logicalWidth,
    required double logicalHeight,
    required double devicePixelRatio,
  }) {
    final target = _rasterSize(
      logicalWidth,
      logicalHeight,
      devicePixelRatio,
    );
    if (target == null) {
      return const DiagramRaster(image: null, pending: null);
    }

    final key = '${svg.length}|${_fnv1a(svg)}|${target.width}x${target.height}';
    final cached = _images.remove(key);
    if (cached != null) {
      // 重新插回末尾，维持「最近使用」顺序。
      _images[key] = cached;
      // 交出去的是 clone：缓存被淘汰时会 dispose 自己那份，若直接把同一对象
      // 交给 widget，正在显示这张图的 widget 会拿着一个已释放的 Image
      // （滚回去重绘时直接 assert / 画不出来）。clone 是独立句柄，
      // 原生内存要等最后一个句柄 dispose 才真正释放。
      return DiagramRaster(image: cached.clone(), pending: null);
    }

    final existing = _inflight[key];
    if (existing != null) {
      return DiagramRaster(image: null, pending: existing);
    }

    final future = _rasterize(svg, target).then<void>((image) {
      _inflight.remove(key);
      if (image == null) return;
      _images[key] = image;
      _evict();
    });
    _inflight[key] = future;
    return DiagramRaster(image: null, pending: future);
  }

  /// 目标像素尺寸；尺寸非法或过大时返回 `null`（调用方退回矢量绘制）。
  ({int width, int height})? _rasterSize(
    double logicalWidth,
    double logicalHeight,
    double devicePixelRatio,
  ) {
    if (!logicalWidth.isFinite ||
        !logicalHeight.isFinite ||
        logicalWidth <= 0 ||
        logicalHeight <= 0) {
      return null;
    }
    final dpr = devicePixelRatio.isFinite && devicePixelRatio > 0
        ? devicePixelRatio
        : 1.0;
    var width = (logicalWidth * dpr).round();
    var height = (logicalHeight * dpr).round();
    if (width <= 0 || height <= 0) return null;

    // 单边超限时按比例缩，保住清晰度又不至于申请一张巨型纹理。
    final maxEdge = math.max(width, height);
    if (maxEdge > kDiagramRasterMaxEdge) {
      final shrink = kDiagramRasterMaxEdge / maxEdge;
      width = math.max(1, (width * shrink).round());
      height = math.max(1, (height * shrink).round());
    }
    if (width * height > kDiagramRasterMaxPixels) {
      final shrink = math.sqrt(kDiagramRasterMaxPixels / (width * height));
      width = math.max(1, (width * shrink).round());
      height = math.max(1, (height * shrink).round());
    }
    return (width: width, height: height);
  }

  Future<ui.Image?> _rasterize(
    String svg,
    ({int width, int height}) target,
  ) async {
    _rasterizeCount++;
    fsvg.PictureInfo? info;
    try {
      // 先确保 SVG 里用到的 Computer Modern 字体已注册，否则光栅化出来的
      // TikZ 图会退化成一堆方块（矢量路径靠 painter 现查字体，烘成图片
      // 之后就固化了，事后补注册没用）。
      await _ensureFonts(svg);
      // 以「逻辑尺寸 = 像素尺寸」录制，再用 toImage 直接取 target 像素，
      // 避免在 Picture 里叠一次缩放导致文字发虚。
      info = fsvg.renderSvgToPicture(
        svg,
        size: ui.Size(target.width.toDouble(), target.height.toDouble()),
      );
      return await info.picture.toImage(target.width, target.height);
    } catch (_) {
      // 光栅化失败不应该让图表消失：调用方拿不到图就继续走矢量渲染。
      return null;
    } finally {
      info?.dispose();
    }
  }

  /// 解析 SVG 里内联的 `@font-face` 并注册到 Flutter 引擎（只做一次）。
  ///
  /// TikZJax 的产物内联了 Computer Modern 字体的 base64（一张图几 MB），
  /// 而 `_fontFaceBlock` 扫一遍整串就要几十毫秒。这里**先一次性扫完**，
  /// 把还需要的字体族的字节全部取出来，再逐个注册；按族各扫一遍在大图上
  /// 是平方级的浪费（实测首次光栅化的字体阶段 1.2s）。
  Future<void> _ensureFonts(String svg) async {
    final families = svgFontFamilies(svg);
    if (families.isEmpty) return;

    final pending = <Future<void>>[];
    final missing = <String>{};
    for (final family in families) {
      if (_loadedFontFamilies.contains(family)) continue;
      final loading = _fontLoading[family];
      if (loading != null) {
        pending.add(loading);
        continue;
      }
      missing.add(family);
    }
    if (missing.isNotEmpty) {
      final bytes = _fontBytesFor(svg, missing);
      for (final family in missing) {
        final font = bytes[family];
        if (font == null) continue;
        final future = _loadFontFamily(family, font);
        _fontLoading[family] = future;
        pending.add(future);
      }
    }
    if (pending.isEmpty) return;
    await Future.wait(pending);
  }

  Future<void> _loadFontFamily(String family, Uint8List bytes) async {
    try {
      final loader = FontLoader(family)
        ..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
      await loader.load();
      _loadedFontFamilies.add(family);
    } catch (_) {
      // 单个字体失败不影响其它字体，也不影响图形本身。
    } finally {
      _fontLoading.remove(family);
    }
  }

  /// 从 SVG 内联的 `<style>` 里取 [wanted] 里各字体族的 `data:` 字体字节。
  ///
  /// 只认 `data:...;base64,`（`injectSvgFontFaces` 注入的就是这种）；外部
  /// `url(...)` 一律跳过——离线场景下没有可加载的地址。整份 SVG **只扫一遍**，
  /// 取满 [wanted] 里所有族就提前结束。
  Map<String, Uint8List> _fontBytesFor(String svg, Set<String> wanted) {
    final result = <String, Uint8List>{};
    if (wanted.isEmpty) return result;
    for (final match in _fontFaceBlock.allMatches(svg)) {
      if (result.length == wanted.length) break;
      final block = match.group(0)!;
      final name = _fontFaceFamily.firstMatch(block)?.group(1);
      if (name == null) continue;
      final family = _normalizeFamily(name);
      if (!wanted.contains(family) || result.containsKey(family)) continue;
      final payload = _fontFaceDataUrl.firstMatch(block)?.group(1);
      if (payload == null) continue;
      try {
        result[family] = base64.decode(payload.replaceAll(RegExp(r'\s+'), ''));
      } on FormatException {
        continue;
      }
    }
    return result;
  }

  void _evict() {
    while (_images.length > _maxEntries) {
      final oldest = _images.keys.first;
      _images.remove(oldest)?.dispose();
    }
  }
}

/// [DiagramRasterCache.obtain] 的结果：要么直接有图，要么等一个 Future。
@immutable
class DiagramRaster {
  const DiagramRaster({required this.image, required this.pending});

  /// 已就绪的光栅图；这是缓存那一份的 **clone**，调用方持有并在换图 / 销毁时
  /// `dispose`（缓存自己被淘汰时也会 dispose 自己那份，两者互不影响）。
  final ui.Image? image;

  /// 正在光栅化的任务；完成后重新 `obtain` 即可拿到 [image]。
  final Future<void>? pending;
}

/// 把一份**静态** SVG 按最终显示尺寸光栅化后贴图绘制。
///
/// 和直接使用 `fsvg.AnimatedSvgPicture.string` 相比，滚动 / 输入时这里只剩
/// `RawImage` 的一次贴图：SVG 只在「内容或尺寸或设备像素比变化」时烘一次。
/// 光栅图还没就绪时退回矢量绘制（首帧不会空白），就绪后自动换成贴图。
///
/// 尺寸由调用方给定（通常来自 `LayoutBuilder` + `diagramScaleForWidth`），
/// 组件本身不读约束，这样「查看大图」的 2× 画布也能复用同一套逻辑。
class DiagramRasterView extends StatefulWidget {
  const DiagramRasterView({
    super.key,
    required this.svg,
    required this.width,
    required this.height,
    this.vectorBuilder,
  });

  /// 已经过主题着色 / 字体注入的最终 SVG 文本。
  final String svg;

  /// 逻辑宽度（即最终落在屏幕上的宽）。
  final double width;

  /// 逻辑高度（即最终落在屏幕上的高）。
  final double height;

  /// 光栅图未就绪（或光栅化失败）时使用的矢量绘制。
  final WidgetBuilder? vectorBuilder;

  @override
  State<DiagramRasterView> createState() => _DiagramRasterViewState();
}

class _DiagramRasterViewState extends State<DiagramRasterView> {
  /// 当前显示的图。**本 widget 自己持有这个句柄**，换图或销毁时必须 dispose
  /// （缓存交出来的是 clone，两者互不影响）。
  ui.Image? _image;

  /// 代际守卫：异步回来的图必须仍然属于当前这轮请求。
  int _generation = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(DiagramRasterView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.svg != widget.svg ||
        oldWidget.width != widget.width ||
        oldWidget.height != widget.height) {
      _resolve();
    }
  }

  @override
  void dispose() {
    // 越界的异步回调会看到 _generation 变了而直接返回，不会再去写已销毁的状态。
    _generation++;
    _image?.dispose();
    _image = null;
    super.dispose();
  }

  /// 换上新的贴图并释放旧句柄。
  void _setImage(ui.Image? next) {
    final previous = _image;
    _image = next;
    if (previous != null && !identical(previous, next)) {
      previous.dispose();
    }
  }

  void _resolve() {
    final generation = ++_generation;
    final raster = DiagramRasterCache.instance.obtain(
      svg: widget.svg,
      logicalWidth: widget.width,
      logicalHeight: widget.height,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    final ready = raster.image;
    if (ready != null) {
      // 这里运行在 didChangeDependencies / didUpdateWidget 里，紧接着就会
      // build，所以只换字段、不 setState（build 期间 setState 会报错）。
      _setImage(ready);
      return;
    }
    final pending = raster.pending;
    if (pending == null) {
      // 尺寸非法或光栅化已失败：退回矢量绘制，别留着上一份 SVG 的旧图。
      _setImage(null);
      return;
    }
    // 正在烘新图：先把旧图摘掉，避免这一帧画的是上一份 SVG（比如改源码后）。
    _setImage(null);
    unawaited(
      pending.then((_) {
        if (!mounted || generation != _generation) return;
        // 重新取一次：命中缓存后同步拿到图。
        final next = DiagramRasterCache.instance
            .obtain(
              svg: widget.svg,
              logicalWidth: widget.width,
              logicalHeight: widget.height,
              devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
            )
            .image;
        if (next == null) return;
        setState(() => _setImage(next));
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    final vector = widget.vectorBuilder;
    return RepaintBoundary(
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: image == null
            ? (vector != null ? vector(context) : const SizedBox.shrink())
            // 用 CustomPaint 而不是 RawImage：句柄归本 widget 所有，
            // 换图 / 销毁时由 [_setImage] 与 [dispose] 释放。换成 RawImage 的话
            // `RenderImage` 会自己 dispose 传进去的 Image，再叠上这里自己的
            // 释放就成了重复 dispose。
            : CustomPaint(
                painter: _DiagramRasterPainter(image),
                size: Size(widget.width, widget.height),
              ),
      ),
    );
  }
}

/// 把一张光栅图铺满整个画布；图没变就不重绘。
class _DiagramRasterPainter extends CustomPainter {
  const _DiagramRasterPainter(this.image);

  final ui.Image image;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_DiagramRasterPainter oldDelegate) =>
      !identical(oldDelegate.image, image);
}

final RegExp _fontFaceBlock = RegExp(
  r'@font-face\s*\{[^}]*\}',
  caseSensitive: false,
);
final RegExp _fontFaceFamily = RegExp(
  r'font-family\s*:\s*([^;]+);',
  caseSensitive: false,
);
final RegExp _fontFaceDataUrl = RegExp(
  r'data:[^,]*;base64,([A-Za-z0-9+/=\s]+)',
  caseSensitive: false,
);

/// 32 位 FNV-1a，用来把整份 SVG 压成一个便宜的缓存键片段。
///
/// 直接拿几 MB 的 SVG 文本当 Map 键会让每次查找都做一次完整字符串哈希与
/// 比较；这里先算摘要，再用 `长度|摘要` 做键——碰撞概率对单页图表足够低，
/// 而真正的正确性由「尺寸也在键里」这一条共同保证。
int _fnv1a(String text) {
  var hash = 0x811c9dc5;
  for (var i = 0; i < text.length; i++) {
    hash ^= text.codeUnitAt(i);
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash;
}
