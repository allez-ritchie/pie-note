import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mermaid_flutter/mermaid_flutter.dart';
import 'package:pie_note/ui/common/strings.dart';
import 'package:pie_note/ui/notes/editor_strings.dart';
import 'package:pie_note/ui/notes/markdown_code_block.dart';
import 'package:pie_note/ui/notes/markdown_mermaid_block.dart';
import 'package:pie_note/ui/notes/markdown_view.dart';
import 'package:pie_note/ui/theme/app_theme.dart';

/// 你的笔记里最典型的那种图：5 个参与者、Note over、`<br/>` 换行、
/// 中英混排。测试里反复用它。
const String kSequenceSource = '''
sequenceDiagram
    participant App as xs9922b_capture
    participant VB as VB 内存池
    participant MIPI as MIPI RX
    participant VII as VII
    participant HW as 硬件

    App->>VB: vs_mal_vb_cfg_set / vs_mal_vb_init
    Note over App,VB: 同时做 sensor_reset(0) / sensor_unreset(0)<br/>必须在 sys_init 之前
    App->>MIPI: vs_mal_sys_init()
    Note over VII: 多路 YUV 必须离线
    App->>VII: vs_mal_vii_dev_pipe_bind(dev0, pipe_i)
    Note over VII: ★★ bind 必须早于 pipe_create<br/>否则 create 返回 0x8005000e
    App->>App: vs_mal_vii_chn_frame_acquire(pipe, chn, timeout)
''';

const String kFlowchartSource = '''
flowchart LR
  A[开始] --> B{判断}
  B -->|是| C[执行动作]
  B -->|否| D[跳过]
  C --> E((结束))
  D --> E
''';

Widget _wrap(
  String content, {
  ThemeData? theme,
  VoidCallback? onTapCodeBlock,
}) {
  return ProviderScope(
    child: MaterialApp(
      theme: theme ?? AppTheme.light(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: MarkdownView(
            content: content,
            onTapCodeBlock: onTapCodeBlock,
          ),
        ),
      ),
    ),
  );
}

/// 拦截系统剪贴板写入，返回可读取的最终文本。
List<String> _mockClipboard(WidgetTester tester) {
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return copied;
}

void main() {
  group('语言识别', () {
    test('mermaid 大小写不敏感，其它语言不是', () {
      expect(isMermaidLanguage('mermaid'), isTrue);
      expect(isMermaidLanguage('Mermaid'), isTrue);
      expect(isMermaidLanguage(' MERMAID '), isTrue);
      expect(isMermaidLanguage('{mermaid}'), isTrue);
      expect(isMermaidLanguage(''), isFalse);
      expect(isMermaidLanguage('python'), isFalse);
      expect(isMermaidLanguage('mmd'), isFalse);
    });
  });

  group('围栏代码块分流', () {
    testWidgets('```mermaid 渲染成图表，不是高亮代码块', (tester) async {
      await tester.pumpWidget(_wrap('```mermaid\n$kFlowchartSource\n```'));
      await tester.pumpAndSettle();

      expect(find.byType(MarkdownMermaidBlock), findsOneWidget);
      expect(find.byType(MarkdownCodeBlock), findsNothing);
    });

    testWidgets('其它语言的代码块行为完全不变（仍是高亮代码块）', (tester) async {
      await tester.pumpWidget(
        _wrap('```python\nprint("hi")\n```\n\n```\n纯文本\n```'),
      );
      await tester.pumpAndSettle();

      expect(find.byType(MarkdownMermaidBlock), findsNothing);
      final blocks = tester.widgetList<MarkdownCodeBlock>(
        find.byType(MarkdownCodeBlock),
      );
      expect(blocks.map((block) => block.language), ['python', '']);
    });

    testWidgets('同一篇里图表与普通代码块可以共存，顺序不乱', (tester) async {
      await tester.pumpWidget(
        _wrap(
          '```mermaid\n$kFlowchartSource\n```\n\n'
          '```dart\nvoid main() {}\n```\n\n'
          '```mermaid\n$kSequenceSource\n```',
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(MarkdownMermaidBlock), findsNWidgets(2));
      expect(find.byType(MarkdownCodeBlock), findsOneWidget);
    });

    testWidgets('未闭合的 mermaid 围栏也按图表处理，不丢源码', (tester) async {
      await tester.pumpWidget(_wrap('```mermaid\nsequenceDiagram\n  A->>B: hi\n'));
      await tester.pumpAndSettle();

      final block = tester.widget<MarkdownMermaidBlock>(
        find.byType(MarkdownMermaidBlock),
      );
      expect(block.code, 'sequenceDiagram\n  A->>B: hi');
    });
  });

  group('图表渲染', () {
    testWidgets('时序图能渲染出非空画布，且解析没有失败提示', (tester) async {
      await tester.pumpWidget(_wrap('```mermaid\n$kSequenceSource\n```'));
      await tester.pumpAndSettle();

      expect(find.byType(CustomPaint), findsWidgets);
      // 没有报错提示说明解析/布局都成功了。
      expect(find.byType(MarkdownMermaidError), findsNothing);
      // 画布有实际尺寸（不是 0×0 的空壳）。
      final size = tester.getSize(find.byType(MarkdownMermaidDiagram));
      expect(size.width, greaterThan(0));
      expect(size.height, greaterThan(0));
    });

    testWidgets('流程图同样能渲染（不只是时序图）', (tester) async {
      await tester.pumpWidget(_wrap('```mermaid\n$kFlowchartSource\n```'));
      await tester.pumpAndSettle();

      expect(find.byType(MarkdownMermaidError), findsNothing);
      final size = tester.getSize(find.byType(MarkdownMermaidDiagram));
      expect(size.width, greaterThan(0));
      expect(size.height, greaterThan(0));
    });

    testWidgets('宽图按可用宽度等比缩小，不撑破正文', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(600, 1200);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap('```mermaid\n$kSequenceSource\n```'));
      await tester.pumpAndSettle();

      final bodyWidth = tester.getSize(find.byType(MarkdownMermaidDiagram)).width;
      final screenWidth = tester.getSize(find.byType(Scaffold)).width;
      // 图表本体不能超出正文可用宽度（否则会出现横向滚动或溢出条纹）。
      expect(bodyWidth, lessThanOrEqualTo(screenWidth));
    });

    testWidgets('同一篇里的两块图宽度一致（不会按内容各自收缩）', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 2400);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrap(
          '```mermaid\n$kFlowchartSource\n```\n\n'
          '```mermaid\n$kSequenceSource\n```',
        ),
      );
      await tester.pumpAndSettle();

      final blocks = find.byType(MarkdownMermaidBlock);
      expect(blocks, findsNWidgets(2));
      expect(
        tester.getSize(blocks.at(0)).width,
        tester.getSize(blocks.at(1)).width,
      );
    });
  });

  group('渲染失败的回退', () {
    testWidgets('语法错时不静默：显示原因 + 保留源码', (tester) async {
      const broken = 'sequenceDiagram\n  A->>B: hi\n  garbage line here';
      await tester.pumpWidget(_wrap('```mermaid\n$broken\n```'));
      await tester.pumpAndSettle();

      // 报错提示里带原因（不是空白，也不是静默消失）。
      expect(find.byType(MarkdownMermaidError), findsOneWidget);
      expect(find.textContaining('图表渲染失败'), findsOneWidget);
      // 源码仍在（可读、可复制，不会丢笔记内容）。
      expect(find.textContaining('garbage line here'), findsWidgets);
    });

    testWidgets('渲染失败时不显示「查看大图」（点开也只有同一段报错）', (tester) async {
      await tester.pumpWidget(
        _wrap('```mermaid\nsequenceDiagram\n  garbage line here\n```'),
      );
      await tester.pumpAndSettle();

      expect(find.text(EditorStrings.mermaidOpenViewer), findsNothing);
      // 复制源码仍然可用。
      expect(find.text(S.copyCode), findsOneWidget);
    });

    testWidgets('实时预览里点失败的源码块仍能就地展开（与代码块手感一致）', (tester) async {
      var tapped = 0;
      await tester.pumpWidget(
        _wrap(
          '```mermaid\nsequenceDiagram\n  garbage line here\n```',
          onTapCodeBlock: () => tapped++,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(MarkdownMermaidBlock));
      await tester.pumpAndSettle();
      expect(tapped, 1);
    });
  });

  group('复制源码', () {
    testWidgets('点复制按钮得到原始 Mermaid 源码（不含围栏）', (tester) async {
      final copied = _mockClipboard(tester);
      await tester.pumpWidget(_wrap('```mermaid\n$kFlowchartSource\n```'));
      await tester.pumpAndSettle();

      await tester.tap(find.text(S.copyCode));
      await tester.pumpAndSettle();

      expect(copied.single, kFlowchartSource);
      // 按钮就地变「已复制」，1.5 秒后恢复。
      expect(find.text(S.codeCopied), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pumpAndSettle();
      expect(find.text(S.copyCode), findsOneWidget);
    });

    testWidgets('复制按钮不触发「点按代码块」回调（与语言角标一致）', (tester) async {
      _mockClipboard(tester);
      var tapped = 0;
      await tester.pumpWidget(
        _wrap('```mermaid\n$kFlowchartSource\n```', onTapCodeBlock: () => tapped++),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text(S.copyCode));
      await tester.pumpAndSettle();
      expect(tapped, 0);
    });
  });

  group('查看大图', () {
    testWidgets('点「查看大图」打开可缩放弹窗，再关掉', (tester) async {
      await tester.pumpWidget(_wrap('```mermaid\n$kSequenceSource\n```'));
      await tester.pumpAndSettle();

      await tester.tap(find.text(EditorStrings.mermaidOpenViewer));
      await tester.pumpAndSettle();

      expect(find.byType(MermaidViewerDialog), findsOneWidget);
      // 弹窗里用的是可缩放/平移的 MermaidView，而不是静态画布。
      expect(find.byType(MermaidView), findsOneWidget);

      await tester.tap(find.byTooltip(EditorStrings.mermaidCloseViewer));
      await tester.pumpAndSettle();
      expect(find.byType(MermaidViewerDialog), findsNothing);
    });

    testWidgets('弹窗里的「编辑源码」关掉弹窗并回调（实时预览就地展开）', (tester) async {
      var tapped = 0;
      await tester.pumpWidget(
        _wrap('```mermaid\n$kSequenceSource\n```', onTapCodeBlock: () => tapped++),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text(EditorStrings.mermaidOpenViewer));
      await tester.pumpAndSettle();
      await tester.tap(find.text(EditorStrings.mermaidEditSource));
      await tester.pumpAndSettle();

      expect(tapped, 1);
      expect(find.byType(MermaidViewerDialog), findsNothing);
    });
  });

  group('主题', () {
    testWidgets('浅色与深色主题下都能渲染（配色跟 App 走）', (tester) async {
      for (final theme in [AppTheme.light(), AppTheme.dark()]) {
        await tester.pumpWidget(
          _wrap('```mermaid\n$kFlowchartSource\n```', theme: theme),
        );
        await tester.pumpAndSettle();
        expect(find.byType(MarkdownMermaidError), findsNothing);
      }
    });

    test('主题映射：字号收敛到 14，背景透明（图表嵌在代码块底色里）', () {
      final light = mermaidThemeFrom(AppTheme.light());
      final dark = mermaidThemeFrom(AppTheme.dark());
      expect(light.fontSize, 14);
      expect(dark.fontSize, 14);
      expect(light.background.alpha, 0);
      // 浅色/深色拿到的是不同配色，不是同一套。
      expect(light.textColor.value, isNot(dark.textColor.value));
    });
  });

  group('Mermaid 代码块与普通代码块的外观', () {
    testWidgets('图表块铺满正文宽度，与代码块等宽', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1600);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrap(
          '```mermaid\n$kFlowchartSource\n```\n\n'
          '```python\nx = 1\n```',
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester.getSize(find.byType(MarkdownMermaidBlock)).width,
        closeTo(tester.getSize(find.byType(MarkdownCodeBlock)).width, 0.5),
      );
    });
  });
}
