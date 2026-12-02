import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:mermaid_core/mermaid_core.dart' as core;
import 'package:mermaid_flutter/mermaid_flutter.dart';

import '../common/strings.dart';
import 'diagram.dart';
import 'editor_strings.dart';
import 'markdown_code_block.dart';
import 'markdown_diagram_block.dart';
import 'markdown_math.dart';

/// ` ```mermaid ` 围栏代码块渲染成图表（而不是一段等宽源码）。
///
/// 分流点在 [MarkdownCodeBlockRouterBuilder]：读 `pre` 节点的 info string，
/// 语言是 `mermaid` 时交给 [MarkdownMermaidBlock]，其它语言仍走
/// [MarkdownCodeBlock] 的语法高亮。因此同一套 Markdown 渲染链（实时预览 /
/// 阅读视图 / 来源正文 / 对话消息）都会自动获得图表能力，不需要各页面分别处理。
///
/// 渲染引擎是 `mermaid_flutter`（mermaid.js 的纯 Dart 移植 + CustomPainter），
/// 不依赖 WebView、不联网：解析、布局、绘制都在本地完成。
///
/// 交互约定：
/// - 图表按可用宽度等比缩小（过宽的图不会撑破正文）；缩到看不清时改为
///   图表内部横向滚动，而不是无限缩小成一条细线；
/// - 右上角角标平时显示 `mermaid`，点按复制源码、就地变「已复制」；
/// - 角标旁的「查看大图」打开可缩放/平移的弹窗，读密集时序图更方便；
/// - 解析失败（语法错、不支持的图类型）时**不静默**：退回等宽源码并提示原因，
///   笔记内容永远不丢。
class MarkdownMermaidBlock extends StatefulWidget {
  const MarkdownMermaidBlock({
    super.key,
    required this.code,
    required this.textStyle,
    this.onTap,
  });

  /// Mermaid 源码（不含围栏与语言标记）。
  final String code;

  /// 回退到源码块时用的等宽样式。
  final TextStyle textStyle;

  /// 点按图表主体时的动作（实时预览用来就地展开该段源码）。
  final VoidCallback? onTap;

  @override
  State<MarkdownMermaidBlock> createState() => _MarkdownMermaidBlockState();
}

class _MarkdownMermaidBlockState extends State<MarkdownMermaidBlock> {
  /// 刚复制过源码：角标临时变成「已复制」，与代码块的手感一致。
  bool _copied = false;
  Timer? _copiedTimer;

  @override
  void dispose() {
    _copiedTimer?.cancel();
    super.dispose();
  }

  Future<void> _copySource() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (!mounted) return;
    _copiedTimer?.cancel();
    setState(() => _copied = true);
    _copiedTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Future<void> _openViewer() async {
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black54,
      builder: (context) => MermaidViewerDialog(
        code: widget.code,
        onTapSource: widget.onTap,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 先探一次场景（结果有缓存）：标题栏据此决定要不要显示「查看大图」——
    // 渲染失败时点开大图只会看到同一段报错源码，没有意义。
    final rendered = renderMermaidScene(widget.code, mermaidThemeFrom(theme)) != null;
    return Material(
      color: markdownCodeBlockBackground(theme),
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(theme, showViewer: rendered),
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
            child: MarkdownMermaidDiagram(
              code: widget.code,
              onTap: widget.onTap,
              onOpenViewer: rendered ? _openViewer : null,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(ThemeData theme, {required bool showViewer}) {
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 4),
      child: Row(
        children: [
          Text(
            kMermaidLanguageLabel,
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
              letterSpacing: 0.3,
            ),
          ),
          const Spacer(),
          if (showViewer)
            _MermaidHeaderButton(
              icon: Icons.open_in_full_rounded,
              label: EditorStrings.mermaidOpenViewer,
              onTap: _openViewer,
            ),
          const SizedBox(width: 2),
          _MermaidHeaderButton(
            icon: _copied ? Icons.check_rounded : Icons.copy_rounded,
            label: _copied ? S.codeCopied : S.copyCode,
            active: _copied,
            onTap: _copySource,
          ),
        ],
      ),
    );
  }
}

/// 图表角标上显示的固定文字。
const String kMermaidLanguageLabel = 'mermaid';

/// 正文里图表最多缩到原尺寸的这个比例；再宽就改为内部横向滚动。
///
/// 继续往下缩会让文字小到不可读（时序图有 5 个以上参与者时很容易超宽），
/// 横向滚动至少保证每个字都能看清。
const double kMermaidMinInlineScale = 0.55;

/// 图表本体：解析 → 布局 → 绘制，按可用宽度等比缩放。
///
/// 单独抽出来是为了让「正文里的缩放态」和「弹窗里的大图」共用同一份
/// 主题/配色逻辑，也让测试可以直接对这块断言。
class MarkdownMermaidDiagram extends StatelessWidget {
  const MarkdownMermaidDiagram({
    super.key,
    required this.code,
    this.onTap,
    this.onOpenViewer,
  });

  final String code;

  /// 点按图表主体（实时预览就地展开源码）。
  final VoidCallback? onTap;

  /// 「查看大图」；为空时不显示该按钮。
  final VoidCallback? onOpenViewer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mermaidTheme = mermaidThemeFrom(theme);
    final scene = renderMermaidScene(code, mermaidTheme);
    if (scene == null) {
      // 失败时不渲染空壳：直接给源码 + 原因（[mermaidSceneError] 里有细节）。
      final fallback = MarkdownMermaidError(
        code: code,
        error: mermaidSceneError(code, mermaidTheme),
        textStyle: markdownCodeBlockTextStyle(theme),
      );
      // 实时预览里点这段源码仍应能就地展开编辑（与代码块的手感一致）。
      if (onTap == null) return fallback;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: fallback,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final natural = scene.size;
        if (natural.width <= 0 || natural.height <= 0) {
          return const SizedBox.shrink();
        }
        // 只缩小不放大：小的流程图保持原始字号，大图等比压进正文宽度。
        final fitScale = maxWidth / natural.width;
        final scale = fitScale >= 1
            ? 1.0
            : fitScale.clamp(kMermaidMinInlineScale, 1.0);
        final scaledWidth = natural.width * scale;
        final scaledHeight = natural.height * scale;

        final painting = SizedBox(
          width: scaledWidth,
          height: scaledHeight,
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minWidth: natural.width,
              maxWidth: natural.width,
              minHeight: natural.height,
              maxHeight: natural.height,
              child: Transform.scale(
                alignment: Alignment.topLeft,
                scale: scale,
                child: SizedBox(
                  width: natural.width,
                  height: natural.height,
                  child: CustomPaint(painter: ScenePainter(scene)),
                ),
              ),
            ),
          ),
        );

        Widget body = painting;
        // 缩到下限仍然超宽：让图表自己横向滚动，而不是把字压成一条线。
        if (scaledWidth > maxWidth) {
          body = SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: painting,
          );
        }
        body = Align(alignment: Alignment.centerLeft, child: body);
        if (onTap != null) {
          body = GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: body,
          );
        }
        return body;
      },
    );
  }
}

/// 场景缓存键：源码 + 主题。
///
/// 用记录（record）而不是 `Object.hash(code, theme)`：哈希是 32 位整数，
/// 两张不同的图撞到同一个哈希会拿到**别人的**场景（画错图比慢更糟）。
/// 记录的 `==` / `hashCode` 按字段逐个比较，没有这个问题。
typedef _SceneKey = (String, core.MermaidTheme);

/// 解析并布局 Mermaid 源码，返回渲染场景；失败返回 null。
///
/// 结果按 `(源码, 主题)` 做小容量 LRU 缓存：Markdown 每次重建（滚动、
/// 光标移动、编辑相邻段落）都会重新 build 这一块，没有缓存就会反复解析
/// 同一张图，长笔记里能明显拖慢输入。
core.RenderScene? renderMermaidScene(String code, core.MermaidTheme theme) {
  final key = (code, theme);
  final cached = _mermaidSceneCache.remove(key);
  if (cached != null) {
    // 命中后重新插入，维持 LRU 顺序。
    _mermaidSceneCache[key] = cached;
    return cached;
  }
  try {
    final scene = core.Mermaid(
      measurer: const FlutterTextMeasurer(),
      theme: theme,
    ).render(code);
    _mermaidSceneCache[key] = scene;
    if (_mermaidSceneCache.length > _mermaidSceneCacheLimit) {
      _mermaidSceneCache.remove(_mermaidSceneCache.keys.first);
    }
    _mermaidSceneErrors.remove(key);
    return scene;
  } catch (error) {
    // 失败原因也要限量：笔记里反复改坏一张图时，每次改都会产生一个新 key。
    if (_mermaidSceneErrors.length >= _mermaidSceneCacheLimit &&
        !_mermaidSceneErrors.containsKey(key)) {
      _mermaidSceneErrors.remove(_mermaidSceneErrors.keys.first);
    }
    _mermaidSceneErrors[key] = error;
    return null;
  }
}

/// 上一次渲染失败的原因（成功时会被清掉）。
Object? mermaidSceneError(String code, core.MermaidTheme theme) =>
    _mermaidSceneErrors[(code, theme)];

const int _mermaidSceneCacheLimit = 16;

final LinkedHashMap<_SceneKey, core.RenderScene> _mermaidSceneCache =
    LinkedHashMap<_SceneKey, core.RenderScene>();

final Map<_SceneKey, Object> _mermaidSceneErrors = <_SceneKey, Object>{};

/// 把 Material 主题映射成 Mermaid 主题（浅色/深色都跟 App 配色一致）。
///
/// 以 `mermaid_flutter` 自带的 [MaterialMermaidTheme.fromTheme] 为基础，
/// 但改两处：
/// - 字号收到 14：它会拿 `bodyMedium.fontSize` 当图内字号，而本 App 的
///   `bodyMedium` 是 15.5/1.7 的正文样式，直接用会显得图表文字偏大；
/// - 背景改透明：图表嵌在代码块底色里，自己再画一层 surface 会多出一个色块。
core.MermaidTheme mermaidThemeFrom(ThemeData theme) {
  return MaterialMermaidTheme.fromTheme(theme).copyWith(
    fontSize: 14,
    background: const core.Color(0x00000000),
  );
}

/// 解析/渲染失败时的回退：等宽源码 + 一行原因说明。
///
/// 不静默吞掉错误是关键：Mermaid 语法很长（`sequenceDiagram`、`flowchart`
/// 各有各的写法），写错一个字就整块消失会让人一头雾水。
class MarkdownMermaidError extends StatelessWidget {
  const MarkdownMermaidError({
    super.key,
    required this.code,
    required this.error,
    required this.textStyle,
  });

  final String code;
  final Object? error;
  final TextStyle textStyle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          decoration: BoxDecoration(
            color: scheme.errorContainer,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.warning_amber_rounded,
                size: 16,
                color: scheme.onErrorContainer,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  EditorStrings.mermaidRenderFailed(_errorMessage(error)),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onErrorContainer,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Text(code, softWrap: false, style: textStyle),
        ),
      ],
    );
  }

  /// 错误文案只保留可读的一行：Mermaid 的异常消息带换行与内部分类名，
  /// 整段塞进提示里会把提示行挤没。
  static String _errorMessage(Object? error) {
    if (error == null) return '未知错误';
    final text = error.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.length <= 160) return text;
    return '${text.substring(0, 160)}…';
  }
}

/// 图表右上角的小按钮（查看大图 / 复制源码）。
class _MermaidHeaderButton extends StatelessWidget {
  const _MermaidHeaderButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = active ? scheme.primary : scheme.onSurfaceVariant;
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(6),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 14, color: color),
                const SizedBox(width: 3),
                Text(
                  label,
                  maxLines: 1,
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

/// 「查看大图」弹窗：可捏合/滚轮缩放、拖动平移，右上角也能全屏。
///
/// 正文里的图表受宽度限制会被缩小，密集的时序图在大屏上也难免字小；
/// 这个弹窗给一个足够大的画布来读细节。
class MermaidViewerDialog extends StatelessWidget {
  const MermaidViewerDialog({super.key, required this.code, this.onTapSource});

  final String code;

  /// 「编辑源码」：先关弹窗再回调（实时预览里即就地展开这一段）。
  final VoidCallback? onTapSource;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1200, maxHeight: 900),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 8, 4),
              child: Row(
                children: [
                  Text(
                    kMermaidLanguageLabel,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const Spacer(),
                  if (onTapSource != null)
                    TextButton.icon(
                      onPressed: () {
                        Navigator.of(context).pop();
                        onTapSource!();
                      },
                      icon: const Icon(Icons.edit_note_rounded, size: 18),
                      label: const Text(EditorStrings.mermaidEditSource),
                    ),
                  IconButton(
                    tooltip: EditorStrings.mermaidCloseViewer,
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: MermaidView(
                  source: code,
                  theme: mermaidThemeFrom(theme),
                  keepLastGoodSceneOnError: false,
                  backgroundColor: theme.colorScheme.surface,
                  errorBuilder: (context, error) => MarkdownMermaidError(
                    code: code,
                    error: error,
                    textStyle: markdownCodeBlockTextStyle(theme),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// `flutter_markdown_plus` 的 `pre` 元素构建器：按 info string 分流。
///
/// - 语言是 `mermaid` → [MarkdownMermaidBlock]（渲染图表）；
/// - 其它语言（含未写语言）→ [MarkdownCodeBlock]（语法高亮 + 复制），
///   即本仓库原有的代码块行为，完全不变。
class MarkdownCodeBlockRouterBuilder extends MarkdownElementBuilder {
  MarkdownCodeBlockRouterBuilder({
    required this.textStyle,
    this.onTapCodeBlock,
    this.mermaidEnabled = true,
  });

  final TextStyle textStyle;

  /// 点按围栏代码块主体时的动作（实时预览传「就地编辑」）。
  final VoidCallback? onTapCodeBlock;

  /// 是否把 ` ```mermaid ` 渲染成图表（关闭时按普通代码块处理）。
  final bool mermaidEnabled;

  @override
  Widget? visitText(md.Text text, TextStyle? preferredStyle) {
    // 正文统一在 visitElementAfterWithContext 里从 element.textContent 取，
    // 这里再产出一份就会把源码渲染两遍。
    return null;
  }

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final language = markdownCodeBlockLanguage(element);
    if (mermaidEnabled && isMermaidLanguage(language)) {
      return MarkdownMermaidBlock(
        code: markdownCodeBlockText(element),
        textStyle: textStyle,
        onTap: onTapCodeBlock,
      );
    }
    if (isMathLanguage(language)) {
      return MarkdownMathBlock(
        tex: markdownCodeBlockText(element),
        language: _mathLanguageLabel(language),
        onTap: onTapCodeBlock,
      );
    }
    if (isTikzLanguage(language)) {
      return MarkdownDiagramBlock(
        kind: DiagramKind.tikz,
        code: markdownCodeBlockText(element),
        textStyle: textStyle,
        onTap: onTapCodeBlock,
      );
    }
    if (isWaveDromLanguage(language)) {
      return MarkdownDiagramBlock(
        kind: DiagramKind.wavedrom,
        code: markdownCodeBlockText(element),
        textStyle: textStyle,
        onTap: onTapCodeBlock,
      );
    }
    return MarkdownCodeBlock(
      code: markdownCodeBlockText(element),
      language: language,
      textStyle: textStyle,
      onTap: onTapCodeBlock,
    );
  }
}

/// 公式代码块角标：去掉个别编辑器带进来的花括号。
String _mathLanguageLabel(String language) {
  final normalized = language.trim().toLowerCase();
  return normalized.replaceAll('{', '').replaceAll('}', '');
}

/// info string 里的语言是不是 Mermaid。
///
/// CommonMark 只保留 info string 的第一个单词，所以这里是精确比较；
/// 大小写不敏感（` ```Mermaid ` 同样有效），并容忍 `{mermaid}` 这类
/// 少见的写法（个别编辑器会把花括号一起留在 info string 里）。
bool isMermaidLanguage(String language) {
  final normalized = language.trim().toLowerCase();
  return normalized == 'mermaid' || normalized == '{mermaid}';
}
