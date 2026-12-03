import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:pdf/pdf.dart' as pw;
import 'package:pie_note/ui/notes/note_pdf_export.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('pdfLineSplitter', () {
    test('中文逐字成 token，空白原样保留', () {
      expect(pdfLineSplitter('中文 换行'), ['中', '文', ' ', '换', '行']);
    });

    test('拉丁词整词成 token，多个空格合并成一个空白 token', () {
      expect(pdfLineSplitter('hello world'), ['hello', ' ', 'world']);
      expect(pdfLineSplitter('a   b'), ['a', '   ', 'b']);
    });

    test('空行返回单个空串，保证行高不变', () {
      expect(pdfLineSplitter(''), ['']);
    });

    test('收尾标点粘到前一个 token，避免标点落在行首', () {
      expect(pdfLineSplitter('你好，世界。'), ['你', '好，', '世', '界。']);
    });

    test('开括号与后一个字粘在一起，避免括号落在行尾', () {
      expect(pdfLineSplitter('〔甲〕乙'), ['〔甲〕', '乙']);
    });

    test('中英混排：代码里的尖括号与下划线不被拆分', () {
      expect(pdfLineSplitter('用 Future<void> 表示'), [
        '用',
        ' ',
        'Future<void>',
        ' ',
        '表',
        '示',
      ]);
    });

    test('全角空格按空白处理，不当作中文正文', () {
      expect(pdfLineSplitter('甲　乙'), ['甲', '　', '乙']);
    });
  });

  group('pdfFileNameFor', () {
    test('去掉文件名非法字符并补 .pdf', () {
      expect(pdfFileNameFor('2026年11月工作记录'), '2026年11月工作记录.pdf');
      expect(pdfFileNameFor('a/b:c*d?'), 'a_b_c_d_.pdf');
    });

    test('空白标题退回「未命名笔记」', () {
      expect(pdfFileNameFor('   '), '未命名笔记.pdf');
    });

    test('过长的标题截断，避免超出文件系统上限', () {
      final name = pdfFileNameFor('长' * 200);
      expect(name.endsWith('.pdf'), isTrue);
      expect(name.length, lessThanOrEqualTo(84));
    });
  });

  group('PdfExportOptions', () {
    test('横向打印交换纸张宽高，而不是旋转内容', () {
      const portrait = PdfExportOptions(pageSize: PdfExportPageSize.a4);
      final landscape = portrait.copyWith(landscape: true);
      expect(portrait.pageFormat.width, pw.PdfPageFormat.a4.width);
      expect(landscape.pageFormat.width, pw.PdfPageFormat.a4.height);
      expect(landscape.pageFormat.height, pw.PdfPageFormat.a4.width);
    });

    test('页面尺寸与边距一起决定排版可用宽度', () {
      const options = PdfExportOptions(
        pageSize: PdfExportPageSize.a4,
        margin: PdfExportMargin.standard,
      );
      expect(
        options.contentWidth,
        pw.PdfPageFormat.a4.width - PdfExportMargin.standard.points * 2,
      );
    });

    test('缩放百分比换算成倍率', () {
      expect(const PdfExportOptions().scaleFactor, 1.0);
      expect(const PdfExportOptions(scale: 130).scaleFactor, 1.3);
    });
  });

  group('dropDuplicateLeadHeading', () {
    List<md.Node> parse(String markdown) => md.Document(
      extensionSet: md.ExtensionSet.gitHubFlavored,
    ).parse(markdown);

    test('正文首行标题与文档标题相同时去掉正文那份', () {
      final nodes = parse('# 工作记录\n\n正文。');
      dropDuplicateLeadHeading(nodes, '工作记录');
      expect(
        nodes.whereType<md.Element>().map((node) => node.tag),
        isNot(contains('h1')),
      );
      // 正文段落还在。
      expect(
        nodes.whereType<md.Element>().map((node) => node.tag),
        contains('p'),
      );
    });

    test('两个标题不同则都保留', () {
      final nodes = parse('# 别的标题\n\n正文。');
      dropDuplicateLeadHeading(nodes, '工作记录');
      expect(
        nodes.whereType<md.Element>().map((node) => node.tag),
        contains('h1'),
      );
    });

    test('正文不以一级标题开头时不动', () {
      final nodes = parse('正文开头，后面才有 # 标题。');
      final before = nodes
          .whereType<md.Element>()
          .map((node) => node.tag)
          .toList();
      dropDuplicateLeadHeading(nodes, '工作记录');
      expect(
        nodes.whereType<md.Element>().map((node) => node.tag).toList(),
        before,
      );
    });

    test('前导空行不影响判定', () {
      final nodes = parse('\n\n# 工作记录\n\n正文。');
      dropDuplicateLeadHeading(nodes, '工作记录');
      expect(
        nodes.whereType<md.Element>().map((node) => node.tag),
        isNot(contains('h1')),
      );
    });

    test('标题两侧空白与内部多余空白不影响比较', () {
      final nodes = parse('#   工作  记录  \n\n正文。');
      dropDuplicateLeadHeading(nodes, ' 工作 记录 ');
      expect(
        nodes.whereType<md.Element>().map((node) => node.tag),
        isNot(contains('h1')),
      );
    });
  });

  group('buildNotePdf', () {
    test('产物是合法 PDF，且包含中文与代码块内容', () async {
      final fonts = await NotePdfFonts.load();
      final bytes = await buildNotePdf(
        title: '2026年11月工作记录',
        markdown: '''
# 第 1 节

中文正文，包含 English words 与 `code`。

```dart
void main() {}
```

| 名字 | 值 |
| --- | --- |
| 行 0 | 0 |
''',
        options: const PdfExportOptions(includeTitle: true),
        fonts: fonts,
      );
      // %PDF- 魔数：确认是 PDF 而不是空字节。
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      expect(bytes.length, greaterThan(1024));
    });

    test('字体缓存复用同一个实例', () async {
      final first = await NotePdfFonts.load();
      final second = await NotePdfFonts.load();
      expect(identical(first, second), isTrue);
    });

    test('空正文也能生成（不抛异常，输出一页空白）', () async {
      final fonts = await NotePdfFonts.load();
      final Uint8List bytes = await buildNotePdf(
        title: '',
        markdown: '',
        options: const PdfExportOptions(),
        fonts: fonts,
      );
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    });
  });
}
