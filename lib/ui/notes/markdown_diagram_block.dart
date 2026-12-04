import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:full_svg_flutter/full_svg_flutter.dart' as fsvg;

import '../common/strings.dart';
import 'diagram.dart';
import 'diagram_platform.dart';
import 'diagram_renderer.dart';
import 'diagram_svg.dart';
import 'editor_strings.dart';
import 'markdown_code_block.dart';

/// ` ```tikz ` / ` ```wavedrom ` 代码块：后台无头 WebView 编译成 SVG，
/// 再由支持 `<text>` / `@font-face` 的 `full_svg_flutter` 绘制。
///
/// 与 Mermaid 块保持同一套交互：
/// - 角标显示引擎名，右上角可「查看大图」、复制源码；
/// - 图表按正文宽度等比缩小，缩到 0.55 仍放不下时改为内部横向滚动；
/// - 失败 / 平台不支持时**不静默**：显示源码 + 原因，内容永远不丢；
/// - 实时预览里点图表主体可让上层就地展开这一段源码。
class MarkdownDiagramBlock extends StatefulWidget {
  const MarkdownDiagramBlock({
    super.key,
    required this.kind,
    required this.code,
    required this.textStyle,
    this.onTap,
  });

  final DiagramKind kind;
  final String code;
  final TextStyle textStyle;
  final VoidCallback? onTap;

  @override
  State<MarkdownDiagramBlock> createState() => _MarkdownDiagramBlockState();
}

class _MarkdownDiagramBlockState extends State<MarkdownDiagramBlock> {
  String? _svg;
  Object? _error;
  bool _loading = true;
  bool _copied = false;
  Timer? _copiedTimer;
  int _requestToken = 0;
  String? _themeSignature;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final theme = Theme.of(context);
    final signature =
        '${theme.brightness.name}|${theme.colorScheme.onSurface.toARGB32()}|'
        '${theme.colorScheme.surfaceContainerHighest.toARGB32()}';
    if (_themeSignature != signature) {
      _themeSignature = signature;
      _reload();
    }
  }

  @override
  void didUpdateWidget(covariant MarkdownDiagramBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.kind != widget.kind || oldWidget.code != widget.code) {
      _reload();
    }
  }

  @override
  void dispose() {
    _copiedTimer?.cancel();
    super.dispose();
  }

  void _reload() {
    final token = ++_requestToken;
    _error = null;
    // 平台没有可用引擎时不必启动 WebView / worker，直接给出源码与提示；
    // 具体是「这里不支持」还是「缺组件 / 缺图形会话」由提示文案区分。
    final unavailable = probeDiagramEngine();
    if (unavailable != null) {
      _loading = false;
      _error = _UnsupportedPlatform(unavailable);
      return;
    }
    final theme = Theme.of(context);
    // 这份 SVG 若已经在内存缓存里（同一篇笔记关掉又打开、切视图回来、滚动
    // 出去再滚回来重建组件），就直接用同步 peek 出的结果顶上，**不显示加载
    // 态**：否则每次重建都要先转一圈、等 `render()` 走完异步链路（实测重开
    // 一次要多等 0.7~2 秒的磁盘读），用户看到的就是「重开还在加载」。
    final peeked = DiagramRenderer.instance.peekCached(
      widget.kind,
      widget.code,
      theme,
    );
    if (peeked != null) {
      _svg = peeked;
      _loading = false;
    } else {
      _svg = null;
      _loading = true;
    }
    unawaited(
      DiagramRenderer.instance
          .render(widget.kind, widget.code, theme)
          .then((svg) {
            if (!mounted || token != _requestToken) return;
            // peek 已经显示同一份 SVG 时不必再 setState 重建一次。
            if (_svg == svg && !_loading) return;
            setState(() {
              _svg = svg;
              _error = null;
              _loading = false;
            });
          })
          .catchError((Object error) {
            if (!mounted || token != _requestToken) return;
            setState(() {
              _svg = null;
              _error = error;
              _loading = false;
            });
          }),
    );
  }

  void _retry() => _reload();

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
    final svg = _svg;
    if (svg == null) return;
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black54,
      builder: (context) => DiagramViewerDialog(
        kind: widget.kind,
        svg: svg,
        onTapSource: widget.onTap,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final showViewer = _svg != null && _error == null;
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
                _buildHeader(theme, showViewer: showViewer),
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
                  child: _buildBody(theme),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(ThemeData theme, {required bool showViewer}) {
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 4),
      child: Row(
        children: [
          Text(
            widget.kind.label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
              letterSpacing: 0.3,
            ),
          ),
          const Spacer(),
          if (showViewer)
            _DiagramHeaderButton(
              icon: Icons.open_in_full_rounded,
              label: EditorStrings.diagramOpenViewer,
              onTap: _openViewer,
            ),
          const SizedBox(width: 2),
          _DiagramHeaderButton(
            icon: _copied ? Icons.check_rounded : Icons.copy_rounded,
            label: _copied ? S.codeCopied : S.copyCode,
            active: _copied,
            onTap: _copySource,
          ),
        ],
      ),
    );
  }

  Widget _buildBody(ThemeData theme) {
    if (_loading) {
      return ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 96),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(height: 10),
              Text(
                EditorStrings.diagramRendering,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (widget.kind == DiagramKind.tikz) ...[
                const SizedBox(height: 4),
                Text(
                  EditorStrings.diagramFirstTikz,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontSize: 11,
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    final error = _error;
    if (error != null || _svg == null) {
      final reason = error is DiagramRenderException
          ? error.message
          : (error is _UnsupportedPlatform
                ? _unsupportedReason(error.reason)
                : _reason(error));
      return _DiagramFallback(
        code: widget.code,
        reason: reason,
        textStyle: widget.textStyle,
        onRetry: error is _UnsupportedPlatform ? null : _retry,
        onTap: widget.onTap,
      );
    }

    final svg = _svg!;
    return _DiagramSvgView(
      svg: svg,
      onTap: widget.onTap,
    );
  }

  static String _unsupportedReason(DiagramEngineUnavailable reason) {
    switch (reason) {
      case DiagramEngineUnavailable.missingWorker:
        return EditorStrings.diagramMissingWorker;
      case DiagramEngineUnavailable.missingDisplay:
        return EditorStrings.diagramMissingDisplay;
      case DiagramEngineUnavailable.unsupportedPlatform:
        return EditorStrings.diagramUnsupportedPlatform;
    }
  }

  static String _reason(Object? error) {
    if (error == null) return '未知错误';
    final text = error.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.length <= 220) return text;
    return '${text.substring(0, 220)}…';
  }
}

/// 平台不可用：用私有类型与真实错误区分，决定是否给「重试」按钮。
/// 带上具体原因，好让提示告诉用户「缺什么」而不是笼统的「不支持」。
class _UnsupportedPlatform {
  const _UnsupportedPlatform(this.reason);

  final DiagramEngineUnavailable reason;
}

/// 正文里的图表：按正文宽度等比缩放，超宽时内部横向滚动。
///
/// 滚动卡顿的修复点就在这里——图表先被光栅化成一张 `ui.Image`
/// （见 `DiagramRasterCache`），之后滚动 / 逐字输入时只剩一次贴图；
/// 只有首次显示、尺寸变化、设备像素比变化或主题切换（SVG 内容变）
/// 才会重新烘一次。光栅图没就绪时仍用矢量绘制兜住首帧。
class _DiagramSvgView extends StatelessWidget {
  const _DiagramSvgView({required this.svg, this.onTap});

  final String svg;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final natural = parseSvgDimensions(svg);
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final scale = diagramScaleForWidth(natural.width, maxWidth);
        final width = natural.width * scale;
        final height = natural.height * scale;

        Widget picture = DiagramRasterView(
          svg: svg,
          width: width,
          height: height,
          vectorBuilder: (context) => fsvg.AnimatedSvgPicture.string(
            svg,
            width: width,
            height: height,
            fit: BoxFit.contain,
          ),
        );
        if (width > maxWidth) {
          picture = SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: picture,
          );
        }
        Widget body = Align(alignment: Alignment.center, child: picture);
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

/// 失败 / 不支持的统一回退：提示 + 源码（保留全部内容）。
class _DiagramFallback extends StatelessWidget {
  const _DiagramFallback({
    required this.code,
    required this.reason,
    required this.textStyle,
    this.onRetry,
    this.onTap,
  });

  final String code;
  final String reason;
  final TextStyle textStyle;
  final VoidCallback? onRetry;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final body = Column(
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
                  EditorStrings.diagramRenderFailed(reason),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onErrorContainer,
                  ),
                ),
              ),
              if (onRetry != null) ...[
                const SizedBox(width: 6),
                InkWell(
                  onTap: onRetry,
                  borderRadius: BorderRadius.circular(4),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 1,
                    ),
                    child: Text(
                      EditorStrings.diagramRetry,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onErrorContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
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
    if (onTap == null) return body;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: body,
    );
  }
}

class _DiagramHeaderButton extends StatelessWidget {
  const _DiagramHeaderButton({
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

/// 「查看大图」弹窗：SVG 是矢量的，放大不糊；支持滚轮 / 捏合缩放与拖动。
///
/// 这里**不**做光栅化：弹窗的卖点就是放到 10× 仍然锐利，烘成固定分辨率的
/// 位图会变糊。改用 `RepaintBoundary` 圈住画面即可——缩放 / 平移只改变
/// 合成层的变换矩阵，不去重放 `AnimatedSvgPainter`（它的 `shouldRepaint`
/// 恒为 true，不隔离的话每拖一次就把整棵 SVG 树重画一遍）。
class DiagramViewerDialog extends StatelessWidget {
  const DiagramViewerDialog({
    super.key,
    required this.kind,
    required this.svg,
    this.onTapSource,
  });

  final DiagramKind kind;
  final String svg;
  final VoidCallback? onTapSource;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final natural = parseSvgDimensions(svg);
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
                    kind.label,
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
                      label: const Text(EditorStrings.diagramEditSource),
                    ),
                  IconButton(
                    tooltip: EditorStrings.diagramCloseViewer,
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: InteractiveViewer(
                minScale: 0.2,
                maxScale: 10,
                boundaryMargin: const EdgeInsets.all(160),
                constrained: false,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: SizedBox(
                    width: natural.width * 2,
                    height: natural.height * 2,
                    child: RepaintBoundary(
                      child: fsvg.AnimatedSvgPicture.string(
                        svg,
                        width: natural.width * 2,
                        height: natural.height * 2,
                        fit: BoxFit.contain,
                      ),
                    ),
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
