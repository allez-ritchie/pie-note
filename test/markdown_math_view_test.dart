import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pie_note/ui/notes/diagram_platform.dart';
import 'package:pie_note/ui/notes/editor_strings.dart';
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

  testWidgets('TikZ 代码块在本平台没有宿主时退化为源码 + 平台提示', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    debugForceDiagramEngineProbe(DiagramEngineUnavailable.unsupportedPlatform);
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      debugClearDiagramEngineProbe();
    });

    await tester.pumpWidget(
      _wrap('```tikz\n\\begin{document}\n\\draw (0,0) -- (1,1);\n\\end{document}\n```'),
    );
    await tester.pump();

    expect(find.byType(MarkdownDiagramBlock), findsOneWidget);
    expect(
      find.textContaining(EditorStrings.diagramUnsupportedPlatform),
      findsOneWidget,
    );
    expect(find.textContaining('\\draw (0,0)'), findsOneWidget);
    // 平台不支持属于永久性状态，不该给一个点了也没用的「重试」。
    expect(find.text(EditorStrings.diagramRetry), findsNothing);
    expect(tester.takeException(), isNull);
  });

  // Linux 的两种「引擎不可用」要给出不同的处置建议：缺组件去找安装包，
  // 缺图形会话去换终端。两条各跑一个用例——同一个 widget 换内容不会重新加载
  // 图表块，塞进一个用例里第二条断言看不到新状态。
  for (final entry in <DiagramEngineUnavailable, String>{
    DiagramEngineUnavailable.missingWorker: EditorStrings.diagramMissingWorker,
    DiagramEngineUnavailable.missingDisplay:
        EditorStrings.diagramMissingDisplay,
  }.entries) {
    testWidgets('Linux 上${entry.key.name}时给出对应提示', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      debugForceDiagramEngineProbe(entry.key);
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        debugClearDiagramEngineProbe();
      });

      await tester.pumpWidget(_wrap('```tikz\n\\draw (0,0) -- (1,1);\n```'));
      await tester.pump();

      expect(find.textContaining(entry.value), findsOneWidget);
      expect(find.textContaining('\\draw (0,0)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
