import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:pie_note/ui/notes/note_pdf_export.dart';
import 'package:pie_note/ui/notes/note_pdf_figures.dart';

/// 让 `flutter test` 里的 mermaid 文字能画出真字形。
///
/// 测试环境的字体管理器是空的（只有 Ahem），mermaid 的 CSS 字体族全部落空、
/// 中文会变成方框。注册文件名与 mermaid 的回退族同名后，渲染结果才与真机一致。
Future<void> _registerTestFonts() async {
  final bytes = await rootBundle.load('assets/fonts/NotoSansSC-Regular.ttf');
  for (final family in ['Arial Unicode MS', 'trebuchet ms', 'verdana']) {
    final loader = FontLoader(family)..addFont(Future.value(bytes));
    await loader.load();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('pdfFigureKey', () {
    test('类型与源码共同决定键，同类不同源码不冲突', () {
      expect(
        pdfFigureKey(PdfFigureKind.mermaid, 'graph LR'),
        isNot(pdfFigureKey(PdfFigureKind.math, 'graph LR')),
      );
      expect(
        pdfFigureKey(PdfFigureKind.math, 'x'),
        isNot(pdfFigureKey(PdfFigureKind.math, 'y')),
      );
    });
  });

  group('图表块识别', () {
    md.Element block(String language, String source) {
      final body = md.Element.text('code', source)
        ..attributes['class'] = 'language-$language';
      return md.Element('pre', [body]);
    }

    test('四类语言都能认出来', () {
      expect(pdfFigureKindOf(block('mermaid', 'graph LR')), PdfFigureKind.mermaid);
      expect(pdfFigureKindOf(block('math', 'x^2')), PdfFigureKind.math);
      expect(pdfFigureKindOf(block('latex', 'x^2')), PdfFigureKind.math);
      expect(pdfFigureKindOf(block('tikz', r'\draw')), PdfFigureKind.tikz);
      expect(
        pdfFigureKindOf(block('wavedrom', '{}')),
        PdfFigureKind.wavedrom,
      );
    });

    test('普通代码块与未知语言不算图表', () {
      expect(pdfFigureKindOf(block('dart', 'void main() {}')), isNull);
      expect(pdfFigureKindOf(block('text', 'hi')), isNull);
    });

    test('取源码时去掉首尾空白，保留中间换行', () {
      expect(
        pdfFigureSourceOf(block('mermaid', '\n  graph LR\n  A-->B\n')),
        'graph LR\n  A-->B',
      );
    });

    test(r'$$ 公式块按 tex 属性取源码', () {
      final element = md.Element.text('math-block', '')..attributes['tex'] = ' x^2 ';
      expect(pdfFigureKindOf(element), PdfFigureKind.math);
      expect(pdfFigureSourceOf(element), 'x^2');
    });
  });

  group('PdfFigureAssets.collect', () {
    test('没有图表块时返回空集合', () async {
      final assets = await PdfFigureAssets.collect('# 标题\n\n普通正文。');
      expect(assets.length, 0);
      expect(assets.lookup(PdfFigureKind.mermaid, 'graph LR'), isNull);
    });

    test('同一段源码只渲染一次（相同键去重）', () async {
      await _registerTestFonts();
      const graph = 'graph LR\n  A-->B';
      final assets = await PdfFigureAssets.collect(
        '```mermaid\n$graph\n```\n\n```mermaid\n$graph\n```',
      );
      expect(assets.length, 1);
      expect(assets.lookup(PdfFigureKind.mermaid, graph), isNotNull);
    });

    test('mermaid 渲染出位图与自然尺寸', () async {
      await _registerTestFonts();
      const graph = 'graph LR\n  A[开始] --> B[结束]';
      final assets = await PdfFigureAssets.collect('```mermaid\n$graph\n```');
      final figure = assets.lookup(PdfFigureKind.mermaid, graph);
      expect(figure, isNotNull);
      expect(figure!.hasImage, isTrue, reason: figure.error);
      expect(figure.png!.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
      expect(figure.width, greaterThan(0));
      expect(figure.height, greaterThan(0));
    });

    test('块级公式渲染出位图', () async {
      const tex = r'\frac{a}{b} + \sqrt{x}';
      final assets = await PdfFigureAssets.collect('```math\n$tex\n```');
      final figure = assets.lookup(PdfFigureKind.math, tex);
      expect(figure, isNotNull);
      expect(figure!.hasImage, isTrue, reason: figure.error);
      expect(figure.png!.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
    });

    test('mermaid 源码写错时降级为源码，不抛异常', () async {
      const broken = 'garbage line here';
      final assets = await PdfFigureAssets.collect('```mermaid\n$broken\n```');
      final figure = assets.lookup(PdfFigureKind.mermaid, broken);
      expect(figure, isNotNull);
      expect(figure!.hasImage, isFalse);
      expect(figure.error, isNotEmpty);
      expect(figure.source, broken);
    });

    test('TikZ 在没有 WebView 的环境降级为源码，不抛异常', () async {
      const tex = r'\draw (0,0) rectangle (1,1);';
      final assets = await PdfFigureAssets.collect('```tikz\n$tex\n```');
      final figure = assets.lookup(PdfFigureKind.tikz, tex);
      expect(figure, isNotNull);
      expect(figure!.hasImage, isFalse);
      expect(figure.error, isNotEmpty);
    });
  });

  group('buildNotePdf 与图表块', () {
    test('图表块以位图嵌入，PDF 明显大于按源码排版的同一篇', () async {
      await _registerTestFonts();
      const graph = 'graph LR\n  A[开始] --> B[结束]';
      final fonts = await NotePdfFonts.load();
      final asset = await PdfFigureAssets.collect('```mermaid\n$graph\n```');
      final withFigure = await buildNotePdf(
        title: '图表',
        markdown: '```mermaid\n$graph\n```',
        options: const PdfExportOptions(),
        fonts: fonts,
        figures: asset,
      );
      final asSource = await buildNotePdf(
        title: '图表',
        markdown: '```text\n$graph\n```',
        options: const PdfExportOptions(),
        fonts: fonts,
        figures: asset,
      );
      expect(String.fromCharCodes(withFigure.take(5)), '%PDF-');
      // 嵌入位图后体积必然大于同样内容的等宽文本排版。
      expect(withFigure.length, greaterThan(asSource.length));
    });

    test('不传 figures 时自己收集图表（对外只给 markdown 也能用）', () async {
      await _registerTestFonts();
      final fonts = await NotePdfFonts.load();
      final auto = await buildNotePdf(
        title: '图表',
        markdown: '```mermaid\ngraph LR\n  A-->B\n```',
        options: const PdfExportOptions(),
        fonts: fonts,
      );
      final plain = await buildNotePdf(
        title: '图表',
        markdown: '```text\ngraph LR\n  A-->B\n```',
        options: const PdfExportOptions(),
        fonts: fonts,
      );
      expect(auto.length, greaterThan(plain.length));
    });
  });
}
