import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:pie_note/ui/notes/diagram.dart';
import 'package:pie_note/ui/notes/markdown_math.dart';

md.Document _document() => md.Document(
  blockSyntaxes: [MathBlockSyntax()],
  inlineSyntaxes: [MathInlineSyntax()],
  extensionSet: md.ExtensionSet.gitHubFlavored,
);

Iterable<md.Element> _elements(md.Node node, String tag) sync* {
  if (node is md.Element) {
    if (node.tag == tag) yield node;
    for (final child in node.children ?? const <md.Node>[]) {
      yield* _elements(child, tag);
    }
  }
}

List<md.Element> _all(md.Node node, String tag) => _elements(node, tag).toList();

void main() {
  group('行内公式语法', () {
    test(r'$...$ 解析成 math-inline 节点并保留源码', () {
      final nodes = _document().parse(r'质能方程 $E=mc^2$ 很简单。');
      final maths = nodes.expand((node) => _all(node, kMathInlineTag)).toList();
      expect(maths, hasLength(1));
      expect(maths.single.attributes['tex'], r'E=mc^2');
    });

    test('公式里的 Markdown 标记不会被二次解析', () {
      final nodes = _document().parse(r'$a_b * c + \frac{1}{2}$');
      final maths = nodes.expand((node) => _all(node, kMathInlineTag)).toList();
      expect(maths, hasLength(1));
      expect(maths.single.attributes['tex'], r'a_b * c + \frac{1}{2}');
    });

    test('美元金额与未配对美元符保持普通文本', () {
      for (final source in [
        r'价格是 $5 和 $10。',
        r'总计 $1,000.00。',
        r'只有开头 $x',
      ]) {
        final nodes = _document().parse(source);
        final maths = nodes.expand((node) => _all(node, kMathInlineTag));
        expect(maths, isEmpty, reason: source);
      }
    });

    test(r'转义 \$ 与行内代码里的 $ 不参与公式', () {
      final escaped = _document().parse(r'转义 \$x\$ 不是公式');
      expect(
        escaped.expand((node) => _all(node, kMathInlineTag)),
        isEmpty,
      );

      final code = _document().parse(r'`$x$` 是代码');
      expect(code.expand((node) => _all(node, kMathInlineTag)), isEmpty);
    });

    test('多行段落里可以出现多个行内公式', () {
      final nodes = _document().parse(r'$a$ 和 $b$');
      final maths = nodes.expand((node) => _all(node, kMathInlineTag)).toList();
      expect(maths.map((e) => e.attributes['tex']), ['a', 'b']);
    });
  });

  group('块级公式语法', () {
    test(r'单行 $$...$$', () {
      final nodes = _document().parse(r'$$E=mc^2$$');
      final maths = nodes.expand((node) => _all(node, kMathBlockTag)).toList();
      expect(maths, hasLength(1));
      expect(maths.single.attributes['tex'], r'E=mc^2');
    });

    test(r'多行 $$ ... $$', () {
      final nodes = _document().parse(r'''$$
\frac{a}{b}
$$''');
      final maths = nodes.expand((node) => _all(node, kMathBlockTag)).toList();
      expect(maths, hasLength(1));
      expect(maths.single.attributes['tex'], r'\frac{a}{b}');
    });

    test('允许最多 3 个前导空格', () {
      final nodes = _document().parse(r'   $$x$$');
      final maths = nodes.expand((node) => _all(node, kMathBlockTag)).toList();
      expect(maths, hasLength(1));
      expect(maths.single.attributes['tex'], 'x');
    });

    test('同一行闭合标记后还有正文时不吞掉正文', () {
      final nodes = _document().parse(r'$$x$$ 后面还有文字');
      final maths = nodes.expand((node) => _all(node, kMathBlockTag));
      expect(maths, isEmpty);
    });

    test(r'未闭合的 $$ 容忍到文末', () {
      final nodes = _document().parse(r'''$$
x+1''');
      final maths = nodes.expand((node) => _all(node, kMathBlockTag)).toList();
      expect(maths, hasLength(1));
      expect(maths.single.attributes['tex'], 'x+1');
    });

    test(r'围栏代码块里的 $$ 不参与公式解析', () {
      final nodes = _document().parse(r'''```
$$x$$
```''');
      expect(nodes.expand((node) => _all(node, kMathBlockTag)), isEmpty);
    });
  });

  group('语言识别', () {
    test('公式语言', () {
      for (final value in ['math', 'latex', 'tex', 'katex', 'MATH', '{math}']) {
        expect(isMathLanguage(value), isTrue, reason: value);
      }
      expect(isMathLanguage('tikz'), isFalse);
      expect(isMathLanguage('python'), isFalse);
    });

    test('TikZ 语言', () {
      for (final value in ['tikz', 'TikZ', 'tikz ']) {
        expect(isTikzLanguage(value), isTrue, reason: value);
      }
      expect(isTikzLanguage('{tikz}'), isTrue);
      expect(isTikzLanguage('latex'), isFalse);
    });

    test('WaveDrom 语言', () {
      for (final value in ['wavedrom', 'WaveDrom', 'wave', 'wavedrom-json']) {
        expect(isWaveDromLanguage(value), isTrue, reason: value);
      }
      expect(isWaveDromLanguage('{wavedrom}'), isTrue);
      expect(isWaveDromLanguage('json'), isFalse);
    });
  });
}
