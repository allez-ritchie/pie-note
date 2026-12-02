import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../common/strings.dart';
import 'editor_strings.dart';
import 'markdown_code_block.dart';

/// 行内公式节点在 Markdown AST 里的 tag。
const String kMathInlineTag = 'math-inline';

/// 块级公式节点在 Markdown AST 里的 tag。
const String kMathBlockTag = 'math-block';

/// 行内公式语法：`$...$`。
///
/// 约定与主流 Markdown 数学扩展一致：
/// - 必须成对出现，且不能跨行；
/// - 不匹配 `$$`（块级公式由 [MathBlockSyntax] 处理）；
/// - 不把 `$5`、`$1,000` 这类金额当成公式（否则普通文本里的美元金额会变成
///   一条报错公式）；
/// - `\$` 由 CommonMark 的反斜杠转义处理，不参与匹配。
class MathInlineSyntax extends md.InlineSyntax {
  MathInlineSyntax()
    : super(
        r'(?<!\\)\$(?!\$)([^$\n]+?)(?<!\\)\$(?!\d)',
        startCharacter: 0x24, // $
      );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final raw = match[1] ?? '';
    final tex = raw.trim();
    if (tex.isEmpty || _looksLikeCurrency(tex)) {
      // 不能返回 false：InlineSyntax.tryMatch 会认为这次匹配成功但不消费字符，
      // 解析器会停在原地。把整段原样写回去，交给后续/普通文本处理。
      parser.addNode(md.Text(match[0]!));
      return true;
    }
    final element = md.Element.withTag(kMathInlineTag);
    element.attributes['tex'] = tex;
    parser.addNode(element);
    return true;
  }
}

/// 金额（`$5`、`$1,000.00`）不当作公式。
bool _looksLikeCurrency(String text) =>
    RegExp(r'^\d[\d\s,.]*$').hasMatch(text);

/// 块级公式语法：`$$ ... $$`。
///
/// 支持两种写法：
/// - 单行：`$$E=mc^2$$`
/// - 多行：
///   ```
///   $$
///   E=mc^2
///   $$
///   ```
///
/// 只处理行首的 `$$`；行内出现的 `$$` 仍按普通文本渲染，避免误伤正文。
class MathBlockSyntax extends md.BlockSyntax {
  @override
  RegExp get pattern => RegExp(r'^ {0,3}\$\$');

  @override
  md.Node? parse(md.BlockParser parser) {
    final firstLine = parser.current.content;
    final opening = firstLine.indexOf(r'$$');
    if (opening < 0) return null;
    final rest = firstLine.substring(opening + 2);
    final sameLineClose = rest.indexOf(r'$$');
    if (sameLineClose >= 0) {
      // 同一行闭合时要求闭合标记之后只剩空白；否则说明这是正文里的
      // `$$...$$ 后续文字`，不应当成块级公式吞掉后面的内容。
      if (rest.substring(sameLineClose + 2).trim().isNotEmpty) return null;
      final tex = rest.substring(0, sameLineClose).trim();
      parser.advance();
      return _mathElement(tex);
    }

    parser.advance();
    final buffer = StringBuffer();
    if (rest.trim().isNotEmpty) buffer.write(rest.trimRight());
    while (!parser.isDone) {
      final line = parser.current.content;
      final close = line.indexOf(r'$$');
      if (close >= 0) {
        final before = line.substring(0, close).trimRight();
        if (before.isNotEmpty) {
          if (buffer.isNotEmpty) buffer.write('\n');
          buffer.write(before);
        }
        parser.advance();
        break;
      }
      if (buffer.isNotEmpty) buffer.write('\n');
      buffer.write(line.trimRight());
      parser.advance();
    }
    return _mathElement(buffer.toString().trim());
  }

  md.Node _mathElement(String tex) {
    final element = md.Element.withTag(kMathBlockTag);
    element.attributes['tex'] = tex;
    return element;
  }
}

/// fenced code block 的语言是否应当当作公式渲染。
///
/// `tikz` 不在此列：它是交给 TikZJax 编译的完整 LaTeX 文档，不是单个公式。
bool isMathLanguage(String language) {
  final normalized = language.trim().toLowerCase();
  return normalized == 'math' ||
      normalized == 'latex' ||
      normalized == 'tex' ||
      normalized == 'katex' ||
      normalized == '{math}';
}

/// 行内公式构建器：把 AST 节点变成可随文字换行的 `WidgetSpan`。
///
/// 返回 `Text.rich` 而不是裸 `Math` 组件，是为了让 flutter_markdown 把它和
/// 前后文字合并进同一个 `TextSpan`，否则公式两侧的文字会各自变成独立的
/// Wrap 子项，长段落会在公式处被硬折行。
class MarkdownMathInlineBuilder extends MarkdownElementBuilder {
  MarkdownMathInlineBuilder({this.textStyle, this.onTap});

  /// 公式继承的正文样式（字号 / 颜色）。
  final TextStyle? textStyle;

  /// 点按公式时的动作；实时预览里传「就地展开本段源码」。
  final VoidCallback? onTap;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final tex = element.attributes['tex'] ?? '';
    if (tex.trim().isEmpty) return null;
    Widget formula = Math.tex(
      tex,
      mathStyle: MathStyle.text,
      textStyle: (parentStyle ?? textStyle)?.copyWith(height: 1.25),
      onErrorFallback: (error) => _MathInlineError(tex: tex, error: error),
    );
    if (onTap != null) {
      formula = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: formula,
      );
    }
    return Text.rich(
      TextSpan(
        children: [
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: formula,
          ),
        ],
      ),
      style: parentStyle,
    );
  }
}

/// 块级公式构建器。
class MarkdownMathBlockBuilder extends MarkdownElementBuilder {
  MarkdownMathBlockBuilder({this.onTap});

  final VoidCallback? onTap;

  @override
  bool isBlockElement() => true;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final tex = element.attributes['tex'] ?? '';
    return MarkdownMathBlock(tex: tex, onTap: onTap);
  }
}

/// 块级公式：居中显示，超宽时在公式块内部横向滚动。
///
/// 视觉上与代码块同色系（[markdownCodeBlockBackground]），右上角有语言角标
/// 与复制按钮；解析失败时保留源码并提示原因，不静默吞掉笔记内容。
class MarkdownMathBlock extends StatefulWidget {
  const MarkdownMathBlock({
    super.key,
    required this.tex,
    this.language = 'latex',
    this.onTap,
  });

  /// 公式源码（不含 `$$` 或围栏）。
  final String tex;

  /// 角标文字（`latex` / `math`）。
  final String language;

  /// 点按公式主体时的动作（实时预览里展开源码）。
  final VoidCallback? onTap;

  @override
  State<MarkdownMathBlock> createState() => _MarkdownMathBlockState();
}

class _MarkdownMathBlockState extends State<MarkdownMathBlock> {
  bool _copied = false;
  Timer? _copiedTimer;

  @override
  void dispose() {
    _copiedTimer?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.tex));
    if (!mounted) return;
    _copiedTimer?.cancel();
    setState(() => _copied = true);
    _copiedTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final formula = Math.tex(
      widget.tex,
      mathStyle: MathStyle.display,
      textStyle: theme.textTheme.bodyLarge?.copyWith(
        fontSize: 18,
        color: scheme.onSurface,
      ),
      onErrorFallback: (error) => _MathBlockError(
        tex: widget.tex,
        error: error,
        textStyle: markdownCodeBlockTextStyle(theme),
      ),
    );

    Widget body = formula;
    if (widget.onTap != null) {
      body = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: body,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.hasBoundedWidth ? constraints.maxWidth : null;
        return SizedBox(
          width: width,
          child: Material(
            color: markdownCodeBlockBackground(theme),
            clipBehavior: Clip.antiAlias,
            borderRadius: BorderRadius.circular(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 8, 0),
                  child: Row(
                    children: [
                      Text(
                        widget.language,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          letterSpacing: 0.3,
                        ),
                      ),
                      const Spacer(),
                      _MathCopyButton(
                        copied: _copied,
                        onTap: _copy,
                      ),
                    ],
                  ),
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                  child: body,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _MathCopyButton extends StatelessWidget {
  const _MathCopyButton({required this.copied, required this.onTap});

  final bool copied;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = copied
        ? theme.colorScheme.primary
        : theme.colorScheme.onSurfaceVariant;
    return Tooltip(
      message: copied ? S.codeCopied : S.copyCode,
      child: Semantics(
        button: true,
        label: copied ? S.codeCopied : S.copyCode,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(6),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  copied ? Icons.check_rounded : Icons.copy_rounded,
                  size: 13,
                  color: color,
                ),
                const SizedBox(width: 3),
                Text(
                  copied ? S.codeCopied : S.copyCode,
                  style: theme.textTheme.labelSmall?.copyWith(color: color),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 行内公式解析失败：显示原文 + 错误提示，保持行内尺寸。
class _MathInlineError extends StatelessWidget {
  const _MathInlineError({required this.tex, required this.error});

  final String tex;
  final FlutterMathException error;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: EditorStrings.mathRenderFailed(_reason(error)),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
        decoration: BoxDecoration(
          color: scheme.errorContainer,
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(
          tex,
          style: TextStyle(
            color: scheme.onErrorContainer,
            fontFamily: 'monospace',
            fontSize: 12,
          ),
        ),
      ),
    );
  }
}

/// 块级公式解析失败：源码 + 原因。
class _MathBlockError extends StatelessWidget {
  const _MathBlockError({
    required this.tex,
    required this.error,
    required this.textStyle,
  });

  final String tex;
  final FlutterMathException error;
  final TextStyle textStyle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      // 这个回退块可能被放进横向滚动容器（公式超宽时），父级宽度是无界的：
      // 不能用 stretch / Expanded，否则会拿到无限宽约束而崩溃。
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          decoration: BoxDecoration(
            color: scheme.errorContainer,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.warning_amber_rounded,
                size: 16,
                color: scheme.onErrorContainer,
              ),
              const SizedBox(width: 6),
              Text(
                EditorStrings.mathRenderFailed(_reason(error)),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onErrorContainer,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(tex, style: textStyle),
      ],
    );
  }
}

String _reason(Object? error) {
  if (error == null) return '未知错误';
  final text = error.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  if (text.length <= 160) return text;
  return '${text.substring(0, 160)}…';
}
