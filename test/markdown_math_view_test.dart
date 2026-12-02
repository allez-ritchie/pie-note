import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pie_note/ui/notes/markdown_diagram_block.dart';
import 'package:pie_note/ui/notes/markdown_math.dart';
import 'package:pie_note/ui/notes/markdown_view.dart';

Widget _wrap(String content) {
  return ProviderScope(
    child: MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: MarkdownView(content: content)),
      ),
    ),
  );
}

void main() {
  testWidgets('行内公式渲染成 Math 组件', (tester) async {
    await tester.pumpWidget(_wrap(r'质能方程 $E=mc^2$ 很简单。'));
    await tester.pump();
    expect(find.byType(Math), findsOneWidget);
    expect(find.textContaining('质能方程'), findsOneWidget);
  });

  testWidgets(r'块级 $$ 公式渲染成公式块', (tester) async {
    await tester.pumpWidget(_wrap(r'''$$
\frac{a}{b}
$$'''));
    await tester.pump();
    expect(find.byType(MarkdownMathBlock), findsOneWidget);
  });

  testWidgets('```math 代码块渲染成公式块', (tester) async {
    await tester.pumpWidget(_wrap('```math\nx^2+y^2=z^2\n```'));
    await tester.pump();
    final block = tester.widget<MarkdownMathBlock>(
      find.byType(MarkdownMathBlock),
    );
    expect(block.language, 'math');
    expect(block.tex, 'x^2+y^2=z^2');
  });

  testWidgets(r'非法公式保留源码并提示，不抛异常', (tester) async {
    await tester.pumpWidget(_wrap(r'$$\frac{a}{$$'));
    await tester.pump();
    expect(find.byType(MarkdownMathBlock), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Linux 上 TikZ 代码块优雅退化为源码 + 平台提示', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    await tester.pumpWidget(
      _wrap('```tikz\n\\begin{document}\n\\draw (0,0) -- (1,1);\n\\end{document}\n```'),
    );
    await tester.pump();

    expect(find.byType(MarkdownDiagramBlock), findsOneWidget);
    expect(find.textContaining('当前平台暂不支持'), findsOneWidget);
    expect(find.textContaining('\\draw (0,0)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
