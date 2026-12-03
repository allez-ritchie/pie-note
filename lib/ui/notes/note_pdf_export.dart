/// 导出为 PDF 的全部实现：设置模型 → Markdown 排版 → 字节 → 落盘 / 分享。
///
/// 设计要点：
/// - **矢量文字**，不做整页截图：导出的 PDF 文字可选中、可搜索、体积小；
/// - 中文靠随 App 打包的 Noto Sans SC 子集（`assets/fonts/`），不依赖系统字体，
///   Android / Linux / Windows 观感一致；pdf 包只嵌入用到的字形子集，
///   2.3 MB 的字体不会让每份 PDF 变成几 MB；
/// - 代码块用 Noto Sans Mono，中文回落到 SC（`fontFallback`）；
/// - 观察口径对齐正文渲染（`markdown_view.dart` 的 `buildMarkdownStyleSheet`），
///   但固定浅色纸张配色，避免深色主题打印成黑纸。
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:markdown/markdown.dart' as md;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../common/app_platform.dart';
import 'markdown_math.dart'
    show MathBlockSyntax, MathInlineSyntax, kMathBlockTag, kMathInlineTag;
import 'note_pdf_figures.dart';
import 'pdf_export_strings.dart';

// ---------------------------------------------------------------------------
// 设置模型
// ---------------------------------------------------------------------------

/// 页面尺寸（Obsidian 的「页面尺寸」下拉就是这个列表）。
enum PdfExportPageSize {
  a3(PdfExportStrings.sizeA3),
  a4(PdfExportStrings.sizeA4),
  a5(PdfExportStrings.sizeA5),
  letter(PdfExportStrings.sizeLetter),
  legal(PdfExportStrings.sizeLegal),
  tabloid(PdfExportStrings.sizeTabloid);

  const PdfExportPageSize(this.label);

  /// 下拉里显示的名字（A4 / Letter 这类不翻译）。
  final String label;

  /// 纸张原始尺寸（纵向）。横向打印时由 [PdfExportOptions.pageFormat] 交换宽高，
  /// 不要用 pdf 包的 `PageOrientation.landscape`：那是把内容旋转 90° 画在
  /// 竖版纸面上，导出结果看起来是「歪的」。
  PdfPageFormat get format => switch (this) {
    PdfExportPageSize.a3 => PdfPageFormat.a3,
    PdfExportPageSize.a4 => PdfPageFormat.a4,
    PdfExportPageSize.a5 => PdfPageFormat.a5,
    PdfExportPageSize.letter => PdfPageFormat.letter,
    PdfExportPageSize.legal => PdfPageFormat.legal,
    PdfExportPageSize.tabloid => const PdfPageFormat(
      11 * PdfPageFormat.inch,
      17 * PdfPageFormat.inch,
    ),
  };
}

/// 页边距档位（默认 2cm，与 pdf 包 A4 自带边距一致）。
enum PdfExportMargin {
  none(PdfExportStrings.marginNone, 0),
  narrow(PdfExportStrings.marginNarrow, PdfPageFormat.cm),
  standard(PdfExportStrings.marginDefault, 2 * PdfPageFormat.cm),
  medium(PdfExportStrings.marginMedium, 2.5 * PdfPageFormat.cm),
  wide(PdfExportStrings.marginWide, 3.5 * PdfPageFormat.cm);

  const PdfExportMargin(this.label, this.points);

  final String label;

  /// 四边统一的边距（PDF 点，1pt = 1/72 inch）。
  final double points;
}

/// 导出设置表单的值。
class PdfExportOptions {
  const PdfExportOptions({
    this.includeTitle = false,
    this.pageSize = PdfExportPageSize.a4,
    this.landscape = false,
    this.margin = PdfExportMargin.standard,
    this.scale = 100,
  });

  static const int minScale = 50;
  static const int maxScale = 200;
  static const int scaleStep = 5;

  /// 是否在正文最前面加上笔记名（作为一级标题）。
  final bool includeTitle;

  final PdfExportPageSize pageSize;

  /// 横向打印。
  final bool landscape;

  final PdfExportMargin margin;

  /// 缩放百分比（[minScale]–[maxScale]，默认 100）：影响字号与行距。
  final int scale;

  double get scaleFactor => scale / 100;

  PdfExportOptions copyWith({
    bool? includeTitle,
    PdfExportPageSize? pageSize,
    bool? landscape,
    PdfExportMargin? margin,
    int? scale,
  }) => PdfExportOptions(
    includeTitle: includeTitle ?? this.includeTitle,
    pageSize: pageSize ?? this.pageSize,
    landscape: landscape ?? this.landscape,
    margin: margin ?? this.margin,
    scale: scale ?? this.scale,
  );

  /// 最终纸张尺寸：横向时把宽高对调。
  PdfPageFormat get pageFormat {
    final format = pageSize.format;
    if (!landscape) return format;
    return PdfPageFormat(format.height, format.width);
  }

  /// 排版可用宽度（已扣掉左右边距）。
  double get contentWidth =>
      math.max(pageFormat.width - margin.points * 2, PdfPageFormat.inch);

  @override
  bool operator ==(Object other) =>
      other is PdfExportOptions &&
      other.includeTitle == includeTitle &&
      other.pageSize == pageSize &&
      other.landscape == landscape &&
      other.margin == margin &&
      other.scale == scale;

  @override
  int get hashCode =>
      Object.hash(includeTitle, pageSize, landscape, margin, scale);
}

// ---------------------------------------------------------------------------
// 字体
// ---------------------------------------------------------------------------

/// 导出用的字体集合：正文 SC 常规 / 粗体 / 斜体，代码等宽常规 / 粗体。
///
/// 子集化发生在 pdf 包内（只嵌入用到的字形），所以这里加载整份字体即可；
/// 进程内只加载一次（TtfFont 解析 + 字符表构建有一点耗时）。
class NotePdfFonts {
  NotePdfFonts._({
    required this.regular,
    required this.bold,
    required this.italic,
    required this.mono,
    required this.monoBold,
  });

  static const String regularAsset = 'assets/fonts/NotoSansSC-Regular.ttf';
  static const String boldAsset = 'assets/fonts/NotoSansSC-Bold.ttf';
  static const String italicAsset = 'assets/fonts/NotoSans-Italic.ttf';
  static const String monoAsset = 'assets/fonts/NotoSansMono-Regular.ttf';
  static const String monoBoldAsset = 'assets/fonts/NotoSansMono-Bold.ttf';

  /// 正文常规（Noto Sans SC 400，覆盖 GB2312 常用字 + 拉丁 + 常用标点）。
  final pw.Font regular;

  /// 正文粗体（Noto Sans SC 700）。
  final pw.Font bold;

  /// 拉丁斜体（Noto Sans Italic 400）；中文没有斜体，靠 fallback 用常规。
  final pw.Font italic;

  /// 代码等宽（Noto Sans Mono 400）。
  final pw.Font mono;

  /// 代码粗体（Noto Sans Mono 700）。
  final pw.Font monoBold;

  static NotePdfFonts? _cached;

  /// 加载并缓存字体；重复调用直接命中缓存。
  static Future<NotePdfFonts> load() async {
    final cached = _cached;
    if (cached != null) return cached;
    final fonts = NotePdfFonts._(
      regular: await _load(regularAsset),
      bold: await _load(boldAsset),
      italic: await _load(italicAsset),
      mono: await _load(monoAsset),
      monoBold: await _load(monoBoldAsset),
    );
    return _cached = fonts;
  }

  /// 测试用：清掉缓存（改了 asset 或想重新计时时调用）。
  static void resetCache() => _cached = null;

  static Future<pw.Font> _load(String asset) async {
    final data = await rootBundle.load(asset);
    return pw.Font.ttf(data);
  }
}

// ---------------------------------------------------------------------------
// 断行
// ---------------------------------------------------------------------------

/// 「行首禁止」的标点：断行时挂到前一个 token 上，避免标点跑到行首。
const String _noBreakBefore = '，。、；：？！）》」』】〉〕］｝”’…—～·%‰℃,.;:?!)]}';

/// 「行尾禁止」的标点（开括号）：断行时与后一个字粘在一起。
const String _noBreakAfter = '（《「『【〈〔［｛“‘([{';

/// 中日韩文字（逐字断行）。全角空格 U+3000 归空白处理，不在这里。
bool _isCjkRune(int rune) =>
    (rune >= 0x2E80 && rune <= 0x9FFF) ||
    (rune >= 0xF900 && rune <= 0xFAFF) ||
    (rune >= 0xFE30 && rune <= 0xFE4F) ||
    (rune >= 0xFF00 && rune <= 0xFFEF) ||
    (rune >= 0x3040 && rune <= 0x30FF) ||
    (rune >= 0xAC00 && rune <= 0xD7AF) ||
    (rune >= 0x3000 && rune <= 0x303F);

bool _isSpaceRune(int rune) =>
    rune == 0x20 ||
    rune == 0x09 ||
    rune == 0x0A ||
    rune == 0x0D ||
    rune == 0x0C ||
    rune == 0x0B ||
    rune == 0xA0 ||
    rune == 0x3000;

/// PDF 排版用的断行切分：把一行文本切成可换行的 token。
///
/// 与 `String.split(RegExp(r'\s'))` 的差别只有两点，都是中文排版必需的：
/// - 中日韩字符**逐字**成 token（否则整段中文被当成一个巨长的单词，只能硬切）；
/// - 空白串**原样保留**成一个 token（配合 `wordSpacing: 0` 才能保住空格宽度，
///   缩进、英文单词间距、代码缩进都靠它）。
///
/// 标点做了最小限度的「避头尾」：收尾标点粘到前一个 token，开括号粘后一个字。
List<String> pdfLineSplitter(String line) {
  if (line.isEmpty) return const [''];
  final runes = line.runes.toList();
  final tokens = <String>[];
  final buffer = StringBuffer();

  void flush() {
    if (buffer.isNotEmpty) {
      tokens.add(buffer.toString());
      buffer.clear();
    }
  }

  void addCjk(int rune) {
    final ch = String.fromCharCode(rune);
    if (tokens.isNotEmpty) {
      final previous = tokens.last;
      final lastRune = previous.runes.isEmpty ? -1 : previous.runes.last;
      // 收尾标点粘前一字；前一 token 是开括号时，把这一字也粘上去，
      // 避免「（」单独掉在行尾。
      final attachToPrevious =
          _noBreakBefore.contains(ch) ||
          _noBreakAfter.contains(String.fromCharCode(lastRune));
      if (attachToPrevious) {
        tokens[tokens.length - 1] = '$previous$ch';
        return;
      }
    }
    tokens.add(ch);
  }

  for (var i = 0; i < runes.length; i++) {
    final rune = runes[i];
    if (_isSpaceRune(rune)) {
      flush();
      final spaces = StringBuffer();
      while (i < runes.length && _isSpaceRune(runes[i])) {
        spaces.writeCharCode(runes[i]);
        i++;
      }
      i--;
      tokens.add(spaces.toString());
      continue;
    }
    if (_isCjkRune(rune)) {
      flush();
      addCjk(rune);
      continue;
    }
    buffer.writeCharCode(rune);
  }
  flush();
  return tokens.isEmpty ? const [''] : tokens;
}

// ---------------------------------------------------------------------------
// 生成
// ---------------------------------------------------------------------------

/// 正文第一个块若是一级标题且文字与文档标题相同，就把它丢掉。
///
/// 笔记正文的首行通常就是 `# 标题`（重命名时会同步改写），此时若再叠加
/// 「将笔记名作为标题」，同一个标题会打印两遍。
void dropDuplicateLeadHeading(List<md.Node> nodes, String title) {
  final wanted = title.trim();
  if (wanted.isEmpty) return;
  md.Node? first;
  for (final node in nodes) {
    if (node is md.Text && node.text.trim().isEmpty) continue;
    first = node;
    break;
  }
  if (first is! md.Element || first.tag != 'h1') return;
  final text = _plainText(first).replaceAll(RegExp(r'\s+'), ' ').trim();
  if (text == wanted) nodes.remove(first);
}

String _plainText(md.Node node) {
  if (node is md.Text) return node.text;
  if (node is md.Element) {
    final buffer = StringBuffer();
    for (final child in node.children ?? const <md.Node>[]) {
      buffer.write(_plainText(child));
    }
    return buffer.toString();
  }
  return '';
}

/// 把一篇 Markdown 笔记排成 PDF 字节。
///
/// [title] 是笔记名（也作为 PDF 元数据里的标题）；[markdown] 是正文；
/// [fonts] 只在测试里显式传入，正常调用会走 [NotePdfFonts.load] 的缓存。
Future<Uint8List> buildNotePdf({
  required String title,
  required String markdown,
  required PdfExportOptions options,
  NotePdfFonts? fonts,
  PdfFigureAssets? figures,
}) async {
  final resolved = fonts ?? await NotePdfFonts.load();
  // 图表（mermaid / 公式 / tikz / wavedrom）必须先异步渲染完，才能同步构建
  // 组件树；预渲染失败只会让那一块退回源码，不会影响整篇导出。
  final assets =
      figures ??
      await PdfFigureAssets.collect(
        markdown,
        bodyEm: 10.5 * options.scaleFactor,
      );
  final renderer = NotePdfRenderer(
    fonts: resolved,
    options: options,
    figures: assets,
  );
  final doc = pw.Document(title: title.trim().isEmpty ? null : title.trim());
  doc.addPage(
    pw.MultiPage(
      pageFormat: options.pageFormat,
      margin: pw.EdgeInsets.all(options.margin.points),
      theme: renderer.theme,
      maxPages: 400,
      build: (_) => renderer.build(title: title, markdown: markdown),
    ),
  );
  return doc.save();
}

/// 固定纸张配色（浅色，打印友好）。
class _Palette {
  const _Palette();

  static const PdfColor ink = PdfColor.fromInt(0xFF1F2328);
  static const PdfColor muted = PdfColor.fromInt(0xFF59636E);
  static const PdfColor link = PdfColor.fromInt(0xFF0969DA);
  static const PdfColor rule = PdfColor.fromInt(0xFFD1D9E0);
  static const PdfColor codeBackground = PdfColor.fromInt(0xFFF2F4F6);
  static const PdfColor quoteBackground = PdfColor.fromInt(0xFFF6F8FA);
  static const PdfColor quoteBar = PdfColor.fromInt(0xFFAFB8C1);
  static const PdfColor tableHeader = PdfColor.fromInt(0xFFF0F3F6);
  static const PdfColor checkboxBorder = PdfColor.fromInt(0xFF8C959F);
}

/// 把一块比可用宽度还宽的图等比缩小；放得下就返回 1.0。
///
/// `pdf` 包的 `WidgetSpan` / `Image` 遇到放不下的内容不会换行也不会裁切，
/// 只会画到纸张外面去——所以超宽必须在渲染侧自己收敛。
double pdfFigureScale(double width, double available) {
  if (!width.isFinite || width <= 0) return 1;
  if (!available.isFinite || available <= 0) return 1;
  return width <= available ? 1 : (available / width).clamp(0.0, 1.0);
}

/// Markdown AST → pdf 组件。
///
/// 与 `markdown_view.dart` 一样用 `markdown` 包解析（GFM 扩展），
/// 但不复用 Flutter 侧的分块逻辑：PDF 需要的是「块 → 组件」的映射。
class NotePdfRenderer {
  NotePdfRenderer({
    required this.fonts,
    required this.options,
    this.figures = const PdfFigureAssets.empty(),
  });

  final NotePdfFonts fonts;
  final PdfExportOptions options;

  /// 预先渲染好的图表（mermaid / 公式 / tikz / wavedrom）。
  final PdfFigureAssets figures;

  /// 正文字号（10.5pt 按缩放比例伸缩）。
  double get _em => 10.5 * options.scaleFactor;

  double get _contentWidth => options.contentWidth;

  pw.ThemeData get theme => pw.ThemeData.withFont(
    base: fonts.regular,
    bold: fonts.bold,
    italic: fonts.italic,
    boldItalic: fonts.bold,
    // SC 缺 ✓ ☑ 这类符号（复选框改为自绘），这里兜底给等宽字体；
    // 斜体只有拉丁字形，中文斜体要最终回落到 SC 常规。
    fontFallback: [fonts.mono, fonts.regular],
  );

  // -- 文本样式 -------------------------------------------------------------

  pw.TextStyle get _bodyStyle => pw.TextStyle(
    fontSize: _em,
    fontNormal: fonts.regular,
    fontBold: fonts.bold,
    fontItalic: fonts.italic,
    fontBoldItalic: fonts.bold,
    color: _Palette.ink,
    // 中文逐字断行靠 lineSplitter，不能再用 pdf 包「每个词后加一个空格」的默认行为。
    wordSpacing: 0,
    letterSpacing: 0,
    lineSpacing: _em * 0.42,
  );

  pw.TextStyle get _codeStyle => _bodyStyle.copyWith(
    fontSize: _em * 0.9,
    fontNormal: fonts.mono,
    fontBold: fonts.monoBold,
    fontItalic: fonts.mono,
    fontBoldItalic: fonts.monoBold,
    fontFallback: [fonts.regular],
    lineSpacing: _em * 0.3,
  );

  pw.TextStyle get _inlineCodeStyle => _codeStyle.copyWith(
    fontSize: _em * 0.92,
    background: const pw.BoxDecoration(color: _Palette.codeBackground),
  );

  pw.TextStyle get _quoteStyle => _bodyStyle.copyWith(color: _Palette.muted);

  pw.TextStyle get _tableCellStyle => _bodyStyle.copyWith(fontSize: _em * 0.92);

  pw.TextStyle get _tableHeaderStyle =>
      _tableCellStyle.copyWith(fontWeight: pw.FontWeight.bold);

  static const List<double> _headingScales = [1.9, 1.55, 1.3, 1.16, 1.06, 1.0];

  pw.TextStyle _headingStyle(int level, {bool documentTitle = false}) {
    final scale = documentTitle
        ? 2.05
        : _headingScales[(level - 1).clamp(0, _headingScales.length - 1)];
    return _bodyStyle.copyWith(
      fontSize: _em * scale,
      fontWeight: pw.FontWeight.bold,
      lineSpacing: _em * 0.3,
    );
  }

  // -- 入口 ----------------------------------------------------------------

  /// 生成整篇的顶层组件列表；`pw.MultiPage` 会按顺序摆放并自动分页。
  List<pw.Widget> build({required String title, required String markdown}) {
    final widgets = <pw.Widget>[];
    final trimmedTitle = title.trim();
    if (options.includeTitle && trimmedTitle.isNotEmpty) {
      widgets.add(_documentTitle(trimmedTitle));
    }
    // encodeHtml: false —— 与 flutter_markdown_plus 保持一致，否则代码块里的
    // `<void>`、正文里的 `&` 会变成 `&lt;void&gt;` / `&amp;`。
    final document = md.Document(
      extensionSet: md.ExtensionSet.gitHubFlavored,
      encodeHtml: false,
      // 块级 `$$...$$` 要靠这个语法变成 kMathBlockTag 节点，才能像正片一样
      // 渲染成公式而不是普通段落文字。
      blockSyntaxes: [MathBlockSyntax()],
      // 行内 `$...$` 同理：没有它，正文里的公式会原样露出 `$E=mc^2$`。
      inlineSyntaxes: [MathInlineSyntax()],
    );
    final nodes = document.parse(markdown);
    // 笔记正文的首行通常就是 `# 标题`（重命名时会同步改写），此时再叠一个
    // 「将笔记名作为标题」就会打印两遍同一个标题。与正文首标题重复时只保留
    // 文档标题这一份。
    if (options.includeTitle && trimmedTitle.isNotEmpty) {
      dropDuplicateLeadHeading(nodes, trimmedTitle);
    }
    widgets.addAll(_blocks(nodes));
    if (widgets.isEmpty) {
      widgets.add(_paragraph(const [], style: _bodyStyle));
    }
    return widgets;
  }

  pw.Widget _documentTitle(String title) => pw.Padding(
    padding: pw.EdgeInsets.only(bottom: _em * 0.9),
    child: _richText([md.Text(title)], _headingStyle(1, documentTitle: true)),
  );

  // -- 块级 ----------------------------------------------------------------

  static const Set<String> _blockTags = {
    'p',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'ul',
    'ol',
    'pre',
    'blockquote',
    'table',
    'hr',
    kMathBlockTag,
  };

  bool _isBlock(md.Node node) =>
      node is md.Element && _blockTags.contains(node.tag);

  /// 渲染一串节点。夹杂在块之间的 inline 节点（列表项里就是这种）会被
  /// 聚成一个段落，遇到块级元素再切开。
  List<pw.Widget> _blocks(
    List<md.Node> nodes, {
    double indent = 0,
    bool insideQuote = false,
    bool tight = false,
  }) {
    final widgets = <pw.Widget>[];
    final pending = <md.Node>[];
    final style = insideQuote ? _quoteStyle : _bodyStyle;

    void flush() {
      if (pending.isEmpty) return;
      final children = List<md.Node>.of(pending);
      pending.clear();
      if (children.every(
        (node) => node is md.Text && node.text.trim().isEmpty,
      )) {
        return;
      }
      widgets.add(
        _paragraph(children, style: style, indent: indent, tight: tight),
      );
    }

    for (final node in nodes) {
      if (_isBlock(node)) {
        flush();
        widgets.addAll(
          _blockWidgets(
            node as md.Element,
            indent: indent,
            insideQuote: insideQuote,
            tight: tight,
          ),
        );
      } else {
        pending.add(node);
      }
    }
    flush();
    return widgets;
  }

  List<pw.Widget> _blockWidgets(
    md.Element element, {
    double indent = 0,
    bool insideQuote = false,
    bool tight = false,
  }) {
    switch (element.tag) {
      case 'p':
        return [
          _paragraph(
            element.children ?? const [],
            style: insideQuote ? _quoteStyle : _bodyStyle,
            indent: indent,
            tight: tight,
          ),
        ];
      case 'h1':
      case 'h2':
      case 'h3':
      case 'h4':
      case 'h5':
      case 'h6':
        final level = int.parse(element.tag.substring(1));
        return [_heading(element, level, indent: indent)];
      case 'ul':
      case 'ol':
        return _list(element, indent: indent, insideQuote: insideQuote);
      case 'pre':
        final figure = _codeFigure(element);
        if (figure != null) return [_figureBlock(figure, indent: indent)];
        return [_codeBlock(element)];
      case kMathBlockTag:
        final blockFigure = figures.lookup(
          PdfFigureKind.math,
          (element.attributes['tex'] ?? '').trim(),
        );
        if (blockFigure != null) {
          return [_figureBlock(blockFigure, indent: indent)];
        }
        return const [];
      case 'blockquote':
        return [_blockquote(element, indent: indent)];
      case 'table':
        return [_table(element)];
      case 'hr':
        return [
          pw.Container(
            width: math.max(_contentWidth - indent, _em),
            height: 0.6,
            margin: pw.EdgeInsets.only(top: _em * 0.5, bottom: _em * 0.9),
            color: _Palette.rule,
          ),
        ];
      default:
        return const [];
    }
  }

  pw.Widget _paragraph(
    List<md.Node> nodes, {
    required pw.TextStyle style,
    double indent = 0,
    bool tight = false,
  }) => pw.Padding(
    padding: pw.EdgeInsets.only(
      left: indent,
      bottom: _em * (tight ? 0.12 : 0.55),
    ),
    child: _richText(nodes, style),
  );

  pw.Widget _heading(md.Element element, int level, {double indent = 0}) {
    final top = switch (level) {
      1 => _em * 1.15,
      2 => _em * 1.0,
      3 => _em * 0.85,
      4 => _em * 0.7,
      5 => _em * 0.6,
      _ => _em * 0.5,
    };
    return pw.Padding(
      padding: pw.EdgeInsets.only(left: indent, top: top, bottom: _em * 0.34),
      child: _richText(element.children ?? const [], _headingStyle(level)),
    );
  }

  pw.Widget _richText(
    List<md.Node> nodes,
    pw.TextStyle style, {
    pw.TextAlign? textAlign,
  }) => pw.RichText(
    text: _inlineSpan(nodes, style),
    lineSplitter: pdfLineSplitter,
    textAlign: textAlign,
    overflow: pw.TextOverflow.span,
  );

  // -- inline --------------------------------------------------------------

  pw.TextSpan _inlineSpan(
    List<md.Node> nodes,
    pw.TextStyle style, {
    pw.AnnotationBuilder? annotation,
  }) {
    final children = <pw.InlineSpan>[];
    for (final node in nodes) {
      if (node is md.Text) {
        if (node.text.isEmpty) continue;
        children.add(pw.TextSpan(text: node.text, style: style));
      } else if (node is md.Element) {
        children.addAll(_inlineElement(node, style));
      }
    }
    return pw.TextSpan(
      style: style,
      children: children,
      annotation: annotation,
    );
  }

  List<pw.InlineSpan> _inlineElement(md.Element element, pw.TextStyle style) {
    switch (element.tag) {
      case 'strong':
        return [
          _inlineSpan(
            element.children ?? const [],
            style.copyWith(fontWeight: pw.FontWeight.bold),
          ),
        ];
      case 'em':
        return [
          _inlineSpan(
            element.children ?? const [],
            style.copyWith(fontStyle: pw.FontStyle.italic),
          ),
        ];
      case 'del':
        return [
          _inlineSpan(
            element.children ?? const [],
            style.copyWith(
              decoration: pw.TextDecoration.lineThrough,
              decorationColor: style.color,
            ),
          ),
        ];
      case 'code':
        return [pw.TextSpan(text: _rawText(element), style: _inlineCodeStyle)];
      case 'a':
        return [_link(element, style)];
      case 'br':
        return [pw.TextSpan(text: '\n', style: style)];
      case 'img':
        final alt = element.attributes['alt']?.trim() ?? '';
        return [
          pw.TextSpan(
            text: alt.isEmpty ? '［图片］' : '［图片：$alt］',
            style: style.copyWith(color: _Palette.muted),
          ),
        ];
      case 'input':
        return const [];
      case kMathInlineTag:
        // 行内公式：KaTeX 排好版后以 WidgetSpan 嵌进这一行，宽度参与断行，
        // 前后文字保持在同一段（与 App 内的 `WidgetSpan` 方案一致）。
        final figure = figures.lookup(
          PdfFigureKind.mathInline,
          (element.attributes['tex'] ?? '').trim(),
        );
        if (figure == null || !figure.hasImage) {
          // 渲染失败时退回 `$tex$` 原文，不让公式凭空消失。
          final tex = (element.attributes['tex'] ?? '').trim();
          return [pw.TextSpan(text: '\$$tex\$', style: style)];
        }
        // 比正文还宽的行内公式（写了个巨型积分之类）必须收敛：`WidgetSpan`
        // 放不下时 pdf 包只会把整块推出页面右边界（不会换行也不会裁切），
        // 这里是唯一能兜住的地方。等比缩小到正文宽度，宁可字小也不能丢内容。
        final maxWidth = math.max(_contentWidth, _em);
        final scale = pdfFigureScale(figure.width, maxWidth);
        return [
          pw.WidgetSpan(
            child: pw.Image(
              pw.MemoryImage(figure.png!),
              width: figure.width * scale,
              height: figure.height * scale,
            ),
          ),
        ];
      default:
        return [_inlineSpan(element.children ?? const [], style)];
    }
  }

  pw.InlineSpan _link(md.Element element, pw.TextStyle style) {
    final href = element.attributes['href'] ?? '';
    final linkStyle = style.copyWith(
      color: _Palette.link,
      decoration: pw.TextDecoration.underline,
      decorationColor: _Palette.link,
    );
    // 「[[笔记标题]]」在 markdown_view 里会被转成 wikilink: 协议，
    // PDF 里没有站内跳转，只保留外观、不加外部链接注解。
    final external = href.startsWith('http://') || href.startsWith('https://');
    return _inlineSpan(
      element.children ?? const [],
      linkStyle,
      annotation: external ? pw.AnnotationUrl(href) : null,
    );
  }

  // -- 列表 ----------------------------------------------------------------

  List<pw.Widget> _list(
    md.Element element, {
    double indent = 0,
    bool insideQuote = false,
  }) {
    final ordered = element.tag == 'ol';
    var number = int.tryParse(element.attributes['start'] ?? '') ?? 1;
    final widgets = <pw.Widget>[];
    for (final node in element.children ?? const <md.Node>[]) {
      if (node is! md.Element || node.tag != 'li') continue;
      final children = List<md.Node>.of(node.children ?? const <md.Node>[]);
      md.Element? checkbox;
      if (children.isNotEmpty &&
          children.first is md.Element &&
          (children.first as md.Element).tag == 'input') {
        checkbox = children.removeAt(0) as md.Element;
      }
      if (ordered) number++;

      final marker = switch (checkbox) {
        final input? => _checkbox(
          input.attributes['checked'] == 'true',
          top: _em * 0.16,
        ),
        null => pw.Padding(
          padding: pw.EdgeInsets.only(top: _em * 0.02),
          child: pw.RichText(
            text: pw.TextSpan(
              text: ordered ? '${number - 1}.' : '•',
              style: _bodyStyle,
            ),
            lineSplitter: pdfLineSplitter,
          ),
        ),
      };

      widgets.add(
        pw.Padding(
          padding: pw.EdgeInsets.only(left: indent, bottom: _em * 0.18),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              // 不要用 SizedBox 包 marker：它把宽度变成**紧约束**，复选框会
              // 被拉成横条。用 Padding 只加间距、不改变子组件的自身尺寸。
              pw.Padding(
                padding: pw.EdgeInsets.only(
                  right: checkbox != null
                      ? _em * 0.45
                      : (ordered ? _em * 0.55 : _em * 0.4),
                ),
                child: marker,
              ),
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: _blocks(
                    children,
                    insideQuote: insideQuote,
                    tight: true,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return widgets;
  }

  /// 任务列表的复选框：字体里没有 ☑ ✓，用矢量画出来。
  pw.Widget _checkbox(bool checked, {double top = 0}) {
    final size = _em * 0.72;
    return pw.Container(
      width: size,
      height: size,
      margin: pw.EdgeInsets.only(top: top),
      child: pw.CustomPaint(
        painter: (canvas, box) {
          const inset = 0.8;
          final w = math.max(box.x - inset * 2, 1.0);
          final h = math.max(box.y - inset * 2, 1.0);
          canvas
            ..setStrokeColor(_Palette.checkboxBorder)
            ..setLineWidth(0.7)
            ..drawRect(inset, inset, w, h)
            ..strokePath();
          if (!checked) return;
          canvas
            ..setStrokeColor(_Palette.ink)
            ..setLineWidth(1.1)
            ..moveTo(inset + w * 0.18, inset + h * 0.52)
            ..lineTo(inset + w * 0.43, inset + h * 0.2)
            ..lineTo(inset + w * 0.86, inset + h * 0.8)
            ..strokePath();
        },
      ),
    );
  }

  // -- 代码块 / 引用 --------------------------------------------------------

  /// 代码块如果是图表（mermaid / 公式 / tikz / wavedrom），返回预渲染结果。
  PdfFigure? _codeFigure(md.Element pre) {
    final kind = pdfFigureKindOf(pre);
    if (kind == null) return null;
    return figures.lookup(kind, pdfFigureSourceOf(pre));
  }

  /// 图表块：等比缩放到正文宽度内、居中，下方留出与段落一致的空隙。
  ///
  /// 渲染失败（平台不支持 WebView、源码写错）时**不静默**：退回等宽源码，
  /// 并在上方加一行灰色说明，与 App 内的退化表现保持一致。
  pw.Widget _figureBlock(PdfFigure figure, {double indent = 0}) {
    if (!figure.hasImage) {
      final reason = figure.error ?? '渲染失败';
      return pw.Padding(
        padding: pw.EdgeInsets.only(left: indent),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Padding(
              padding: pw.EdgeInsets.only(bottom: _em * 0.28),
              child: _richText(
                [md.Text(PdfExportStrings.figureFallback(reason))],
                _bodyStyle.copyWith(
                  color: _Palette.muted,
                  fontSize: _em * 0.86,
                ),
              ),
            ),
            _codeBlockSource(figure.source),
          ],
        ),
      );
    }
    final available = math.max(_contentWidth - indent, _em);
    final scale = pdfFigureScale(figure.width, available);
    return pw.Container(
      width: _contentWidth,
      padding: pw.EdgeInsets.only(
        left: indent,
        top: _em * 0.3,
        bottom: _em * 0.85,
      ),
      child: pw.Center(
        child: pw.Image(
          pw.MemoryImage(figure.png!),
          width: figure.width * scale,
          height: figure.height * scale,
        ),
      ),
    );
  }

  String _codeText(md.Element pre) {
    final code = pre.children?.whereType<md.Element>().firstWhere(
      (element) => element.tag == 'code',
      orElse: () => md.Element.text('code', ''),
    );
    return _rawText(code ?? md.Element.text('code', ''));
  }

  String _rawText(md.Node node) {
    if (node is md.Text) return node.text;
    if (node is md.Element) {
      final buffer = StringBuffer();
      for (final child in node.children ?? const <md.Node>[]) {
        buffer.write(_rawText(child));
      }
      return buffer.toString();
    }
    return '';
  }

  /// 代码块：一行一个组件，跨页时背景连续（整块作为一个 Column 可以分页）。
  pw.Widget _codeBlock(md.Element pre) {
    return _codeBlockSource(_codeText(pre));
  }

  /// 把一段原始文本按代码块排版（图表渲染失败时也走这里输出源码）。
  pw.Widget _codeBlockSource(String source) {
    final text = source.replaceAll('\r\n', '\n');
    final lines = text.split('\n');
    while (lines.isNotEmpty && lines.last.trim().isEmpty) {
      lines.removeLast();
    }
    if (lines.isEmpty) lines.add('');
    final width = _contentWidth;

    final children = <pw.Widget>[];
    for (var i = 0; i < lines.length; i++) {
      final isFirst = i == 0;
      final isLast = i == lines.length - 1;
      final line = lines[i];
      children.add(
        pw.Container(
          width: width,
          color: _Palette.codeBackground,
          padding: pw.EdgeInsets.only(
            left: _em * 0.6,
            right: _em * 0.6,
            top: isFirst ? _em * 0.42 : 0,
            bottom: isLast ? _em * 0.46 : 0,
          ),
          child: line.isEmpty
              ? pw.SizedBox(height: _em * 1.25)
              : pw.RichText(
                  text: pw.TextSpan(text: line, style: _codeStyle),
                  lineSplitter: pdfLineSplitter,
                ),
        ),
      );
    }
    return pw.Padding(
      padding: pw.EdgeInsets.only(bottom: _em * 0.85),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: children,
      ),
    );
  }

  pw.Widget _blockquote(md.Element element, {double indent = 0}) => pw.Padding(
    padding: pw.EdgeInsets.only(left: indent, bottom: _em * 0.2),
    child: pw.Container(
      width: math.max(_contentWidth - indent, _em),
      decoration: const pw.BoxDecoration(
        color: _Palette.quoteBackground,
        border: pw.Border(
          left: pw.BorderSide(color: _Palette.quoteBar, width: 2.4),
        ),
      ),
      padding: pw.EdgeInsets.fromLTRB(_em * 0.75, _em * 0.22, _em * 0.4, 0),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: _blocks(element.children ?? const [], insideQuote: true),
      ),
    ),
  );

  // -- 表格 ----------------------------------------------------------------

  pw.Widget _table(md.Element table) {
    final rows = <pw.TableRow>[];
    var columnCount = 0;

    void addRow(List<md.Node> cells, bool header) {
      final widgets = <pw.Widget>[];
      for (final cell in cells) {
        if (cell is! md.Element) continue;
        final align = switch (cell.attributes['align']) {
          'center' => pw.TextAlign.center,
          'right' => pw.TextAlign.right,
          _ => pw.TextAlign.left,
        };
        widgets.add(
          pw.Container(
            padding: pw.EdgeInsets.symmetric(
              horizontal: _em * 0.45,
              vertical: _em * 0.3,
            ),
            color: header ? _Palette.tableHeader : null,
            child: _richText(
              cell.children ?? const [],
              header ? _tableHeaderStyle : _tableCellStyle,
              textAlign: align,
            ),
          ),
        );
      }
      columnCount = math.max(columnCount, widgets.length);
      rows.add(
        pw.TableRow(
          repeat: header,
          children: widgets,
          verticalAlignment: pw.TableCellVerticalAlignment.top,
        ),
      );
    }

    for (final section in table.children ?? const <md.Node>[]) {
      if (section is! md.Element) continue;
      final header = section.tag == 'thead';
      for (final row in section.children ?? const <md.Node>[]) {
        if (row is! md.Element || row.tag != 'tr') continue;
        addRow(row.children ?? const [], header);
      }
    }

    if (rows.isEmpty) return pw.SizedBox();

    return pw.Padding(
      padding: pw.EdgeInsets.only(top: _em * 0.15, bottom: _em * 0.9),
      child: pw.Table(
        border: const pw.TableBorder(
          top: pw.BorderSide(color: _Palette.rule, width: 0.5),
          bottom: pw.BorderSide(color: _Palette.rule, width: 0.5),
          left: pw.BorderSide(color: _Palette.rule, width: 0.5),
          right: pw.BorderSide(color: _Palette.rule, width: 0.5),
          horizontalInside: pw.BorderSide(color: _Palette.rule, width: 0.5),
          verticalInside: pw.BorderSide(color: _Palette.rule, width: 0.5),
        ),
        columnWidths: {
          for (var i = 0; i < columnCount; i++) i: const pw.FlexColumnWidth(1),
        },
        children: rows,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 保存 / 分享
// ---------------------------------------------------------------------------

/// 导出结果：桌面端直接写文件，移动端交给系统分享面板。
enum PdfExportOutcome { saved, shared, cancelled }

/// [saveNotePdf] 的结果：桌面端带用户选择的保存路径，移动端带临时文件路径。
class PdfExportResult {
  const PdfExportResult({required this.outcome, this.path});

  final PdfExportOutcome outcome;

  /// 写出的文件路径；用户取消时为 null。
  final String? path;
}

/// 由笔记名生成建议文件名：去掉文件系统不接受的字符，空则用占位名。
String pdfFileNameFor(String title) {
  final trimmed = title.trim();
  final sanitized = trimmed
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final base = sanitized.isEmpty ? PdfExportStrings.untitled : sanitized;
  final limited = base.length > 80 ? base.substring(0, 80) : base;
  return '$limited.pdf';
}

/// 把 PDF 落盘：桌面端弹「另存为」，移动端写到临时目录再调系统分享。
Future<PdfExportResult> saveNotePdf(
  Uint8List bytes, {
  required String fileName,
}) async {
  if (AppPlatform.isDesktop) {
    final location = await getSaveLocation(
      suggestedName: fileName,
      acceptedTypeGroups: const [
        XTypeGroup(label: 'PDF', extensions: ['pdf']),
      ],
    );
    if (location == null) {
      return const PdfExportResult(outcome: PdfExportOutcome.cancelled);
    }
    final path = location.path.toLowerCase().endsWith('.pdf')
        ? location.path
        : '${location.path}.pdf';
    await File(path).writeAsBytes(bytes, flush: true);
    return PdfExportResult(outcome: PdfExportOutcome.saved, path: path);
  }

  final directory = await getTemporaryDirectory();
  final file = File('${directory.path}${Platform.pathSeparator}$fileName');
  await file.writeAsBytes(bytes, flush: true);
  await SharePlus.instance.share(
    ShareParams(
      files: [XFile(file.path, mimeType: 'application/pdf')],
      fileNameOverrides: [fileName],
      subject: fileName,
    ),
  );
  return PdfExportResult(outcome: PdfExportOutcome.shared, path: file.path);
}
