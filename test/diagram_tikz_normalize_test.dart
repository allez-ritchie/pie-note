import 'package:flutter_test/flutter_test.dart';
import 'package:pie_note/ui/notes/diagram.dart';

/// 用户从 Obsidian / Overleaf 复制过来的原始片段：完整文档 + standalone 外壳 +
/// circuitikz + 标签里的 `\text{k}`。这条在真机上曾经只报一句
/// 「TiKZ/LaTeX 编译失败，请检查语法」，回归测试固定住修复后的产物。
const String _userSource = r'''\documentclass[border=10pt]{standalone}
\usepackage[american]{circuitikz} % 使用美式电路符号标准（锯齿形电阻）

\begin{document}
\begin{circuitikz}
    \draw (0,0) to[sV, l=$V_{in}$] (0,3);
    \draw (0,3) to[R, l=$R_1$, a=$10\text{k}\Omega$] (4,3);
    \draw (4,3) to[C, l=$C_1$, a=$100\text{nF}$] (4,0);
    \draw (0,0) -- (4,0);
    \draw (2,0) node[ground]{};
    \draw (4,3) to[short, -o] (5.5,3) node[right]{$V_{out}$};
    \draw (4,0) to[short, -o] (5.5,0) node[right]{GND};
\end{circuitikz}
\end{document}''';

void main() {
  group('normalizeTikzSource', () {
    test('裸图形命令自动补 tikzpicture 与 document', () {
      final out = normalizeTikzSource(
        r'\node at (0,0) {Hello};'
        '\n'
        r'\draw (0,0) -- (1,1);',
      );
      expect(out.startsWith(r'\begin{document}'), isTrue);
      expect(out, contains(r'\begin{tikzpicture}'));
      expect(out, contains(r'\end{tikzpicture}'));
      expect(out.trimRight().endsWith(r'\end{document}'), isTrue);
      expect(out, contains(r'\node at (0,0) {Hello};'));
    });

    test('只有 tikzpicture 环境时补 document，不重复包 tikzpicture', () {
      final out = normalizeTikzSource(
        r'\begin{tikzpicture}'
        '\n'
        r'\draw (0,0) -- (1,1);'
        '\n'
        r'\end{tikzpicture}',
      );
      expect(out.startsWith(r'\begin{document}'), isTrue);
      expect(RegExp(r'\\begin\{tikzpicture\}').allMatches(out).length, 1);
      expect(out.trimRight().endsWith(r'\end{document}'), isTrue);
    });

    test('circuitikz / tikzcd 自己就是画布，不再包一层 tikzpicture', () {
      final out = normalizeTikzSource(
        r'\begin{circuitikz}'
        '\n'
        r'\draw (0,0) to[R] (2,0);'
        '\n'
        r'\end{circuitikz}',
      );
      expect(out, isNot(contains(r'\begin{tikzpicture}')));
      expect(out.startsWith(r'\begin{document}'), isTrue);
    });

    test('完整文档剥掉 \\documentclass，保留其余导言区与正文', () {
      const source =
          r'''\documentclass{article}
\usepackage{tikz}
\begin{document}
\begin{tikzpicture}
\draw (0,0) -- (1,1);
\end{tikzpicture}
\end{document}''';
      final out = normalizeTikzSource(source);
      expect(out, isNot(contains(r'\documentclass')));
      expect(out.startsWith(r'\usepackage{tikz}'), isTrue);
      expect(RegExp(r'\\begin\{document\}').allMatches(out).length, 1);
      expect(RegExp(r'\\end\{document\}').allMatches(out).length, 1);
      expect(out, contains(r'\draw (0,0) -- (1,1);'));
    });

    test('\\documentstyle 与带选项的 \\documentclass 都会被剥掉', () {
      expect(
        normalizeTikzSource(
          r'\documentstyle[12pt]{article}'
          '\n'
          r'\begin{document} x \end{document}',
        ),
        isNot(contains(r'\documentstyle')),
      );
      expect(
        normalizeTikzSource(
          r'\documentclass[border=10pt,varwidth]{standalone}'
          '\n'
          r'\begin{document} x \end{document}',
        ),
        isNot(contains(r'\documentclass')),
      );
    });

    test('引擎里不存在的外壳宏包被去掉，同行的其它宏包保留', () {
      final out = normalizeTikzSource(
        r'''\documentclass{article}
\usepackage[utf8]{inputenc}
\usepackage[T1]{fontenc}
\usepackage{lmodern}
\usepackage{microtype}
\usepackage[math,graphicx]{standalone}
\usepackage{xcolor, preview}
\begin{document}
\begin{tikzpicture}
\draw (0,0) -- (1,1);
\end{tikzpicture}
\end{document}''',
      );
      expect(out, isNot(contains('inputenc')));
      expect(out, isNot(contains('fontenc')));
      expect(out, isNot(contains('lmodern')));
      expect(out, isNot(contains('microtype')));
      expect(out, isNot(contains('standalone')));
      expect(out, isNot(contains('preview')));
      expect(out, contains(r'\usepackage{xcolor}'));
    });

    test('只写宏包不写 document 时，导言区被抬到 document 之前', () {
      final out = normalizeTikzSource(
        r'\usepackage{tikz-cd}'
        '\n'
        r'\begin{tikzcd}'
        '\n'
        r'A \arrow[r] & B'
        '\n'
        r'\end{tikzcd}',
      );
      final preamble = out.split(r'\begin{document}').first;
      expect(preamble, contains(r'\usepackage{tikz-cd}'));
      expect(out, contains(r'\begin{tikzcd}'));
    });

    test('用到 \\text{} 时自动补 amsmath（用户自己写过就不重复）', () {
      final withText = normalizeTikzSource(
        r'\draw (0,0) node {$10\text{k}\Omega$};',
      );
      expect(withText, contains(r'\usepackage{amsmath}'));

      final alreadyHas = normalizeTikzSource(
        r'\usepackage{amsmath}'
        '\n'
        r'\draw (0,0) node {$10\text{k}\Omega$};',
      );
      expect(RegExp(r'\\usepackage\{amsmath\}').allMatches(alreadyHas).length, 1);

      final mathtools = normalizeTikzSource(
        r'\usepackage{mathtools}'
        '\n'
        r'\draw (0,0) node {$10\text{k}\Omega$};',
      );
      expect(mathtools, isNot(contains(r'\usepackage{amsmath}')));
    });

    test('用到 \\mathbb 时自动补 amssymb', () {
      final out = normalizeTikzSource(r'\draw (0,0) node {$\mathbb{R}$};');
      expect(out, contains(r'\usepackage{amssymb}'));
    });

    test('逗号分隔的宏包列表里已含 amsmath 时不重复补', () {
      final out = normalizeTikzSource(
        r'\usepackage{xcolor,amsmath}'
        '\n'
        r'\draw (0,0) node {$10\text{k}$};',
      );
      expect(RegExp(r'\\usepackage\{amsmath\}').allMatches(out).length, 0);
      expect(out, contains(r'\usepackage{xcolor,amsmath}'));
    });

    test('没有数学宏时不会凭空塞宏包', () {
      final out = normalizeTikzSource(r'\draw (0,0) circle (1cm);');
      expect(out, isNot(contains('amsmath')));
      expect(out, isNot(contains('amssymb')));
    });

    test('用户原始片段：剥外壳 + 补 amsmath + 只保留一个 document', () {
      final out = normalizeTikzSource(_userSource);
      expect(out, isNot(contains(r'\documentclass')));
      expect(out, isNot(contains('standalone')));
      expect(out.startsWith(r'\usepackage[american]{circuitikz}'), isTrue);
      expect(out, contains(r'\usepackage{amsmath}'));
      expect(RegExp(r'\\begin\{document\}').allMatches(out).length, 1);
      expect(RegExp(r'\\end\{document\}').allMatches(out).length, 1);
      expect(RegExp(r'\\begin\{circuitikz\}').allMatches(out).length, 1);
      expect(out, contains(r'\draw (2,0) node[ground]{};'));
    });

    test('大小写不一致的 document 标记同样识别', () {
      final out = normalizeTikzSource(
        r'\BEGIN{DOCUMENT}'
        '\n'
        r'\draw (0,0) -- (1,1);'
        '\n'
        r'\END{DOCUMENT}',
      );
      expect(RegExp(r'\\begin\{document\}').allMatches(out).length, 1);
      expect(out, contains(r'\draw (0,0) -- (1,1);'));
    });

    test('空源码原样返回', () {
      expect(normalizeTikzSource(''), '');
      expect(normalizeTikzSource('   '), '');
    });

    test('首尾空白会被去掉', () {
      final out = normalizeTikzSource(r'  \draw (0,0)--(1,1);  ');
      expect(out, contains(r'\draw (0,0)--(1,1);'));
      expect(out.startsWith(' '), isFalse);
      expect(out.endsWith(' '), isFalse);
    });
  });
}
