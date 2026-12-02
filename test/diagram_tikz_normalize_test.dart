import 'package:flutter_test/flutter_test.dart';
import 'package:pie_note/ui/notes/diagram.dart';

void main() {
  group('normalizeTikzSource', () {
    test('裸图形命令自动补 tikzpicture 与 document', () {
      final out = normalizeTikzSource(
        r'\node at (0,0) {Hello};' '\n' r'\draw (0,0) -- (1,1);',
      );
      expect(out.startsWith(r'\begin{document}'), isTrue);
      expect(out, contains(r'\begin{tikzpicture}'));
      expect(out, contains(r'\end{tikzpicture}'));
      expect(out.trimRight().endsWith(r'\end{document}'), isTrue);
      expect(out, contains(r'\node at (0,0) {Hello};'));
    });

    test('只有 tikzpicture 环境时补 document，不重复包 tickpicture', () {
      final out = normalizeTikzSource(
        r'\begin{tikzpicture}' '\n' r'\draw (0,0) -- (1,1);' '\n'
        r'\end{tikzpicture}',
      );
      expect(out.startsWith(r'\begin{document}'), isTrue);
      expect(
        RegExp(r'\\begin\{tikzpicture\}').allMatches(out).length,
        1,
      );
      expect(out.trimRight().endsWith(r'\end{document}'), isTrue);
    });

    test('完整文档原样返回', () {
      const source = r'''\documentclass{article}
\begin{document}
\begin{tikzpicture}
\draw (0,0) -- (1,1);
\end{tikzpicture}
\end{document}''';
      expect(normalizeTikzSource(source), source);
    });

    test('大小写不一致也识别为完整文档', () {
      const source = r'\BEGIN{DOCUMENT} x \END{DOCUMENT}';
      expect(normalizeTikzSource(source), source);
    });

    test('空源码原样返回', () {
      expect(normalizeTikzSource(''), '');
      expect(normalizeTikzSource('   '), '');
    });

    test('首尾空白会被去掉', () {
      expect(normalizeTikzSource(r'  \draw (0,0)--(1,1);  '), contains(r'\draw (0,0)--(1,1);'));
      expect(normalizeTikzSource(r'  \draw (0,0)--(1,1);  ').startsWith(' '), isFalse);
    });
  });
}
