/// 导出 PDF 时把 ` ```mermaid ` / ` ```math ` / ` ```tikz ` / ` ```wavedrom `
/// 代码块（以及块级 `$$...$$` 公式）预先渲染成位图。
///
/// 为什么要「预先」：`pdf` 包的组件树是同步构建的（`pw.MultiPage.build` 返回
/// `List<Widget>`），而 Mermaid 解析、KaTeX 排版、TikZ 编译都是异步的。因此
/// 导出流程分成两段：先把整篇里所有图表块收集起来、并发渲染成 PNG，再同步
/// 构建组件树从这张表里取图（见 `note_pdf_export.dart` 的 `buildNotePdf`）。
///
/// 为什么烘成位图而不是直接塞 SVG：`pdf` 包的 `pw.SvgImage` 遇到 `<text>`
/// 节点会走 base14 字体的 Latin1 编码，中文直接抛
/// `Invalid argument (string): Contains invalid characters.`；`customFontLookup`
/// 也挡不住这条路径。光栅化后外观与 App 内完全一致，也不需要再关心字体。
///
/// 尺寸口径：Mermaid / TikZ / WaveDrom 的自然尺寸都是 CSS 像素（96dpi），
/// 而 PDF 用 pt（72dpi），所以统一乘 [kPdfFigurePointsPerCssPx]（0.75）换算，
/// 这样 TikZ 里 10pt 的字、Mermaid 里 14px 的字落到 PDF 里都跟正文字号相当。
library;

import 'dart:async';
import 'dart:convert' show base64;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show ByteData, FontLoader, rootBundle;
import 'package:full_svg_flutter/full_svg_flutter.dart' as fsvg;
import 'package:katex_dart/katex_dart.dart' as katex;
import 'package:markdown/markdown.dart' as md;
import 'package:mermaid_flutter/mermaid_flutter.dart' show renderSceneToPng;

import '../theme/app_theme.dart';
import 'diagram.dart';
import 'diagram_platform.dart';
import 'diagram_renderer.dart';
import 'diagram_svg.dart';
import 'markdown_code_block.dart';
import 'markdown_math.dart';
import 'markdown_mermaid_block.dart';
import 'note_pdf_export.dart' show NotePdfFonts;

/// 图表类型。
enum PdfFigureKind {
  mermaid,
  math,

  /// 行内公式 `$...$`：与块级公式同一套排版，只是 `displayMode: false`，
  /// 尺寸按行高收敛，作为 [pw.WidgetSpan] 嵌在段落里。
  mathInline,
  tikz,
  wavedrom;

  String get id => name;
}

/// CSS 像素（96dpi）→ PDF pt（72dpi）。
const double kPdfFigurePointsPerCssPx = 72 / 96;

/// 光栅化精度：每个 pt 用多少像素。4 ≈ 288dpi，打印清晰、体积可接受。
const double kPdfFigurePixelsPerPoint = 4;

/// KaTeX 排版时的基准放大倍数。
///
/// `katex_dart` 的内部 em 是 44，乘上这个倍数就是 SVG 里的 em 像素值；
/// 落到 PDF 时再按「em 像素 × 0.75 = 正文字号」缩回去。
const double _katexFontScale = 1.0;

/// 一张已渲染（或渲染失败）的图表。
class PdfFigure {
  const PdfFigure({
    required this.kind,
    required this.source,
    this.png,
    this.width = 0,
    this.height = 0,
    this.error,
  });

  final PdfFigureKind kind;

  /// 原始源码（降级时原样输出）。
  final String source;

  /// PNG 字节；为 `null` 表示渲染失败，调用方应退回源码。
  final Uint8List? png;

  /// 嵌进 PDF 时的宽高（pt），已按正文口径归一。
  final double width;
  final double height;

  /// 失败原因（渲染成功时为 `null`）。
  final String? error;

  bool get hasImage => png != null && width > 0 && height > 0;
}

/// 一篇笔记里所有图表的渲染结果，按 `(类型, 源码)` 索引。
class PdfFigureAssets {
  const PdfFigureAssets(this._figures);

  const PdfFigureAssets.empty() : _figures = const {};

  final Map<String, PdfFigure> _figures;

  PdfFigure? lookup(PdfFigureKind kind, String source) =>
      _figures[pdfFigureKey(kind, source)];

  int get length => _figures.length;

  /// 扫一遍 Markdown，把所有图表块并发渲染好。
  ///
  /// 单张图失败只影响它自己（[PdfFigure.error] 有值，导出时退回源码），
  /// 绝不让整篇导出失败。
  static Future<PdfFigureAssets> collect(
    String markdown, {
    double bodyEm = 10.5,
  }) async {
    final jobs = <String, Future<PdfFigure>>{};
    final document = md.Document(
      extensionSet: md.ExtensionSet.gitHubFlavored,
      encodeHtml: false,
      blockSyntaxes: [MathBlockSyntax()],
      // 行内公式也要收集：段落里的 `$E=mc^2$` 同样要预先排好版。
      inlineSyntaxes: [MathInlineSyntax()],
    );

    void visit(md.Node node) {
      if (node is! md.Element) return;
      final kind = pdfFigureKindOf(node);
      if (kind != null) {
        final source = pdfFigureSourceOf(node);
        if (source.trim().isNotEmpty) {
          final key = pdfFigureKey(kind, source);
          jobs[key] ??= renderPdfFigure(kind, source, bodyEm: bodyEm);
        }
      }
      for (final child in node.children ?? const <md.Node>[]) {
        visit(child);
      }
    }

    for (final node in document.parse(markdown)) {
      visit(node);
    }
    if (jobs.isEmpty) return const PdfFigureAssets.empty();

    final entries = await Future.wait(
      jobs.entries.map((entry) async => MapEntry(entry.key, await entry.value)),
    );
    return PdfFigureAssets({
      for (final entry in entries) entry.key: entry.value,
    });
  }
}

/// 缓存键：类型 + 源码（同一段图表在正文里出现多次只渲染一次）。
String pdfFigureKey(PdfFigureKind kind, String source) =>
    '${kind.id}\u0000$source';

/// 这个块级节点是不是要渲染成图表；不是则返回 `null`。
PdfFigureKind? pdfFigureKindOf(md.Element element) {
  if (element.tag == kMathBlockTag) return PdfFigureKind.math;
  if (element.tag == kMathInlineTag) return PdfFigureKind.mathInline;
  if (element.tag != 'pre') return null;
  final language = markdownCodeBlockLanguage(element);
  if (language.isEmpty) return null;
  if (isMermaidLanguage(language)) return PdfFigureKind.mermaid;
  if (isMathLanguage(language)) return PdfFigureKind.math;
  if (isTikzLanguage(language)) return PdfFigureKind.tikz;
  if (isWaveDromLanguage(language)) return PdfFigureKind.wavedrom;
  return null;
}

/// 取出图表块的源码。
String pdfFigureSourceOf(md.Element element) {
  if (element.tag == kMathBlockTag || element.tag == kMathInlineTag) {
    return (element.attributes['tex'] ?? '').trim();
  }
  return markdownCodeBlockText(element).trim();
}

/// 渲染一张图表。失败时返回带 [PdfFigure.error] 的空图，不抛异常。
Future<PdfFigure> renderPdfFigure(
  PdfFigureKind kind,
  String source, {
  double bodyEm = 10.5,
}) async {
  try {
    switch (kind) {
      case PdfFigureKind.mermaid:
        return await _renderMermaid(source, bodyEm);
      case PdfFigureKind.math:
        return await _renderMath(source, bodyEm, displayMode: true);
      case PdfFigureKind.mathInline:
        return await _renderMath(source, bodyEm, displayMode: false);
      case PdfFigureKind.tikz:
      case PdfFigureKind.wavedrom:
        return await _renderDiagram(kind, source);
    }
  } catch (error) {
    return PdfFigure(kind: kind, source: source, error: _shortError(error));
  }
}

// ---------------------------------------------------------------------------
// 各类型的渲染
// ---------------------------------------------------------------------------

Future<PdfFigure> _renderMermaid(String source, double bodyEm) async {
  await _ensureFigureFontFamily();
  // 主题默认字体族是 `Roboto`：桌面端多半没装，`flutter test` 更是一个
  // 字体都没有，文字会退回 Ahem（拉丁变方块、中文直接空白）。PDF 里的图表
  // 必须与设备装了什么字体无关，所以统一指到 App 自带的那份。
  final theme = mermaidThemeFrom(
    AppTheme.light(),
  ).copyWith(fontFamily: _figureFontFamily);
  final scene = renderMermaidScene(source, theme);
  if (scene == null) {
    final error = mermaidSceneError(source, theme);
    return PdfFigure(
      kind: PdfFigureKind.mermaid,
      source: source,
      error: _shortError(error ?? '无法解析 Mermaid 源码'),
    );
  }
  final width = scene.size.width * kPdfFigurePointsPerCssPx;
  final height = scene.size.height * kPdfFigurePointsPerCssPx;
  if (!_validSize(width, height)) {
    return PdfFigure(
      kind: PdfFigureKind.mermaid,
      source: source,
      error: '图的尺寸无效',
    );
  }
  // 目标像素 = pt × 4，而 renderSceneToPng 的 ratio 是相对「CSS 像素」的。
  final ratio = _clampPixelRatio(
    kPdfFigurePixelsPerPoint * kPdfFigurePointsPerCssPx,
    scene.size.width,
    scene.size.height,
  );
  final png = await renderSceneToPng(scene, pixelRatio: ratio);
  return PdfFigure(
    kind: PdfFigureKind.mermaid,
    source: source,
    png: png,
    width: width,
    height: height,
  );
}

Future<PdfFigure> _renderMath(
  String tex,
  double bodyEm, {
  required bool displayMode,
}) async {
  final svg = katex.renderToSvg(
    tex,
    options: katex.KatexOptions(
      displayMode: displayMode,
      fontSize: _katexFontScale,
      throwOnError: false,
    ),
  );
  final dims = parseSvgDimensions(svg, fallback: const SvgDimensions(120, 40));
  // SVG 里的 em 是 44 × _katexFontScale 像素；把它换算到正文字号。
  final emPx = 44 * _katexFontScale;
  final ratio = bodyEm / (emPx * kPdfFigurePointsPerCssPx);
  return _renderSvg(
    displayMode ? PdfFigureKind.math : PdfFigureKind.mathInline,
    tex,
    svg,
    width: dims.width * kPdfFigurePointsPerCssPx * ratio,
    height: dims.height * kPdfFigurePointsPerCssPx * ratio,
    sourceSize: dims,
  );
}

Future<PdfFigure> _renderDiagram(PdfFigureKind kind, String source) async {
  final diagramKind = kind == PdfFigureKind.tikz
      ? DiagramKind.tikz
      : DiagramKind.wavedrom;
  final unavailable = probeDiagramEngine();
  if (unavailable != null) {
    return PdfFigure(
      kind: kind,
      source: source,
      error: unavailable == DiagramEngineUnavailable.missingDisplay
          ? _diagramMissingDisplayMessage
          : _diagramUnsupportedMessage,
    );
  }
  final String svg;
  try {
    svg = await DiagramRenderer.instance.render(
      diagramKind,
      source,
      AppTheme.light(),
    );
  } on DiagramRenderException catch (error) {
    // 引擎自己报的错（源码写错、缺宏包）信息量足够，原样透出。
    return PdfFigure(
      kind: kind,
      source: source,
      error: _shortError(error.message),
    );
  } catch (_) {
    // 引擎没起来 / 平台通道缺失（比如 `flutter test`）：这句断言原文对用户
    // 毫无意义，换成人能读懂的说明，源码仍然照常导出。
    return PdfFigure(
      kind: kind,
      source: source,
      error: _diagramUnavailableMessage,
    );
  }
  final dims = parseSvgDimensions(svg, fallback: const SvgDimensions(360, 200));
  return _renderSvg(
    kind,
    source,
    svg,
    width: dims.width * kPdfFigurePointsPerCssPx,
    height: dims.height * kPdfFigurePointsPerCssPx,
    sourceSize: dims,
  );
}

const String _diagramUnsupportedMessage =
    '当前平台不支持渲染该图表（需要 Android / Windows / Linux 桌面端）';
const String _diagramMissingDisplayMessage =
    '当前没有图形会话（DISPLAY / WAYLAND_DISPLAY 为空），无法渲染该图表';
const String _diagramUnavailableMessage = '图表渲染引擎不可用';

// ---------------------------------------------------------------------------
// SVG → PNG
// ---------------------------------------------------------------------------

Future<PdfFigure> _renderSvg(
  PdfFigureKind kind,
  String source,
  String svg, {
  required double width,
  required double height,
  required SvgDimensions sourceSize,
}) async {
  if (!_validSize(width, height)) {
    return PdfFigure(kind: kind, source: source, error: '图的尺寸无效');
  }
  final target = _rasterSize(width, height);
  if (target == null) {
    return PdfFigure(kind: kind, source: source, error: '图太大，无法光栅化');
  }
  await _ensureSvgFonts(svg);
  fsvg.PictureInfo? info;
  ui.Image? image;
  try {
    // 直接按目标像素尺寸排版，避免在 Picture 里再叠一次缩放导致文字发虚。
    info = fsvg.renderSvgToPicture(
      svg,
      size: ui.Size(target.width.toDouble(), target.height.toDouble()),
    );
    image = await info.picture.toImage(target.width, target.height);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) {
      return PdfFigure(kind: kind, source: source, error: '光栅化失败');
    }
    return PdfFigure(
      kind: kind,
      source: source,
      png: data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      width: width,
      height: height,
    );
  } catch (error) {
    return PdfFigure(kind: kind, source: source, error: _shortError(error));
  } finally {
    image?.dispose();
    info?.dispose();
  }
}

bool _validSize(double width, double height) =>
    width.isFinite &&
    height.isFinite &&
    width > 0 &&
    height > 0 &&
    width * height > 0;

/// 目标像素尺寸；非法或过大时返回 `null`。
({int width, int height})? _rasterSize(double widthPt, double heightPt) {
  var width = (widthPt * kPdfFigurePixelsPerPoint).round();
  var height = (heightPt * kPdfFigurePixelsPerPoint).round();
  if (width <= 0 || height <= 0) return null;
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

/// Mermaid 的 `renderSceneToPng` 直接按 CSS 像素放大，这里限制一下倍数。
double _clampPixelRatio(double ratio, double cssWidth, double cssHeight) {
  var resolved = ratio.isFinite && ratio > 0 ? ratio : 1.0;
  const maxDimension = 16384;
  const maxPixels = 64 * 1024 * 1024;
  final width = cssWidth * resolved;
  final height = cssHeight * resolved;
  if (width > maxDimension || height > maxDimension) {
    resolved *= maxDimension / math.max(width, height);
  }
  final pixels = (cssWidth * resolved) * (cssHeight * resolved);
  if (pixels > maxPixels) {
    resolved *= math.sqrt(maxPixels / pixels);
  }
  return resolved <= 0 ? 1.0 : resolved;
}

// ---------------------------------------------------------------------------
// SVG 内联字体注册
// ---------------------------------------------------------------------------

/// 已注册到 Flutter 引擎的字体族（引擎不允许注销，同一个族只注册一次）。
final Set<String> _registeredFamilies = <String>{};
final Map<String, Future<void>> _familyLoading = <String, Future<void>>{};

Future<ByteData?>? _fallbackFont;

const String _fallbackFamilyAsset = NotePdfFonts.regularAsset;

/// mermaid 图里文字用的字体族名。
///
/// 必须是 App 自己注册过的族（见 [_ensureFigureFontFamily]），不能依赖
/// 系统字体：`Roboto` 在桌面 Linux 上不一定存在，`flutter test` 里更是只有
/// Ahem（拉丁字符会画成实心方块、中文空白）。
const String _figureFontFamily = 'PieNotePdfFigure';

final Map<String, Future<void>> _figureFontLoading = <String, Future<void>>{};

/// 把 App 内置字体注册成 [_figureFontFamily]，让 mermaid / SVG 文字都能画出来。
///
/// 注册一次即可（引擎不允许注销同名族），失败也不阻断渲染——图里的线条与
/// 结构仍然有意义。
Future<void> _ensureFigureFontFamily() {
  if (_registeredFamilies.contains(_figureFontFamily)) {
    return Future<void>.value();
  }
  final pending = _figureFontLoading[_figureFontFamily];
  if (pending != null) return pending;
  final future = () async {
    try {
      final bytes = await _loadFallbackFont();
      if (bytes == null) return;
      final loader = FontLoader(_figureFontFamily)
        ..addFont(Future.value(bytes));
      await loader.load();
      _registeredFamilies.add(_figureFontFamily);
    } catch (_) {
      // 没字体也照常渲染：结构与线条不依赖字形。
    } finally {
      _figureFontLoading.remove(_figureFontFamily);
    }
  }();
  _figureFontLoading[_figureFontFamily] = future;
  return future;
}

/// 注册 SVG 里用到的字体族。
///
/// - SVG 自带 `@font-face`（TikZ 的 Computer Modern 就是这种）时用它的字节；
/// - 否则退到 App 打包的 Noto Sans SC（WaveDrom 的 `sans-serif`、KaTeX 里
///   `\text{中文}` 产生的 `<text>` 节点都属于这一种：这些字形本来就不在
///   数学字体里，正是需要中文兜底的地方）。
///
/// 必须在光栅化**之前**注册：`full_svg_flutter` 画 `<text>` 时才查字体表，
/// 烘成图片之后补注册已经来不及了。
Future<void> _ensureSvgFonts(String svg) async {
  final families = svgFontFamilies(svg);
  if (families.isEmpty) return;
  final pending = <Future<void>>[];
  for (final family in families) {
    if (_registeredFamilies.contains(family)) continue;
    final existing = _familyLoading[family];
    if (existing != null) {
      pending.add(existing);
      continue;
    }
    final future = _registerFamily(svg, family);
    _familyLoading[family] = future;
    pending.add(future);
  }
  if (pending.isEmpty) return;
  await Future.wait(pending);
}

Future<void> _registerFamily(String svg, String family) async {
  try {
    final bytes = _inlineFontBytes(svg, family) ?? await _loadFallbackFont();
    if (bytes == null) return;
    final loader = FontLoader(family)..addFont(Future.value(bytes));
    await loader.load();
    _registeredFamilies.add(family);
  } catch (_) {
    // 单个字体失败不影响图形本身（文字可能退化，但线条还在）。
  } finally {
    _familyLoading.remove(family);
  }
}

Future<ByteData?> _loadFallbackFont() {
  return _fallbackFont ??= () async {
    try {
      return await rootBundle.load(_fallbackFamilyAsset);
    } catch (_) {
      return null;
    }
  }();
}

final RegExp _fontFaceBlock = RegExp(r'@font-face\s*\{[^}]*\}');
final RegExp _fontFaceFamily = RegExp(r'''font-family\s*:\s*["']?([^;"'}]+)''');
final RegExp _fontFaceDataUrl = RegExp(
  '''url\\(\\s*["']?\\s*data:[^,;]*;base64,([A-Za-z0-9+/=\\s]+)["']?\\s*\\)''',
);

/// 从 SVG 内联 `<style>` 里取该字体族的 `data:` 字体字节。
ByteData? _inlineFontBytes(String svg, String family) {
  for (final match in _fontFaceBlock.allMatches(svg)) {
    final block = match.group(0)!;
    final name = _fontFaceFamily.firstMatch(block)?.group(1);
    if (name == null) continue;
    if (name.trim().toLowerCase() != family) continue;
    final payload = _fontFaceDataUrl.firstMatch(block)?.group(1);
    if (payload == null) continue;
    try {
      final bytes = base64.decode(payload.replaceAll(RegExp(r'\s+'), ''));
      return ByteData.sublistView(bytes);
    } on FormatException {
      continue;
    }
  }
  return null;
}

String _shortError(Object? error) {
  final text = error is String ? error : (error?.toString() ?? '未知错误');
  final single = text.replaceAll('\n', ' ').trim();
  return single.length <= 160 ? single : '${single.substring(0, 160)}…';
}
