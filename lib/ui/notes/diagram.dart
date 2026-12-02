import 'package:flutter/foundation.dart';

/// 由后台无头 WebView 编译的图表类型。
enum DiagramKind {
  /// TikZ：完整 LaTeX 文档，经 TikZJax（TeX → WASM → SVG）编译。
  tikz,

  /// WaveDrom：数字时序图，源码是 JSON5。
  wavedrom;

  String get id => name;

  /// 角标文字与缓存命名都用它。
  String get label => name;
}

/// info string 是否为 TikZ（大小写不敏感，容忍 `{tikz}` 写法）。
bool isTikzLanguage(String language) {
  final normalized = language.trim().toLowerCase();
  return normalized == 'tikz' || normalized == '{tikz}';
}

/// info string 是否为 WaveDrom。
///
/// WaveDrom 的官方写法是 ` ```wavedrom `，这里额外接受 `wave` 与
/// `wavedrom-json` 两个常见别名，方便从其它笔记软件迁入。
bool isWaveDromLanguage(String language) {
  final normalized = language.trim().toLowerCase();
  return normalized == 'wavedrom' ||
      normalized == '{wavedrom}' ||
      normalized == 'wave' ||
      normalized == '{wave}' ||
      normalized == 'wavedrom-json';
}

/// 当前平台是否有可用的无头 WebView。
///
/// flutter_inappwebview 官方实现覆盖 Android / Windows（以及 iOS / macOS），
/// **没有 Linux**。Linux 桌面端仍会编译、但 TikZ / WaveDrom 退化为「源码 +
/// 平台不支持提示」，公式与 Mermaid 不受影响。
bool get isDiagramEngineSupported {
  if (kIsWeb) return false;
  return defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.windows;
}

/// 把用户写的 TikZ 源码补成 TikZJax 能吃的完整 LaTeX 文档。
///
/// TikZJax 内部固定执行 `\input input.tex \end`，**只会**编译完整文档，
/// 所以下面三种在别处（Obsidian、Overleaf、笔记软件）都很常见的写法直接丢给它
/// 会报 `TikZ/LaTeX 编译失败`：
///
/// 1. 只写图形命令（`\node ...; \draw ...;`）——缺 `tikzpicture` 与 document；
/// 2. 只写 `\begin{tikzpicture}...\end{tikzpicture}`——缺 document；
/// 3. 已经写了 `\begin{document}` 的完整文档——**原样返回**，不重复包。
///
/// 判断依据只认字面标记（大小写不敏感），不做 LaTeX 语法分析：`\documentclass`
/// 单独出现但没 `\begin{document}` 的片段仍会被包进 document，这是有意的宽容。
String normalizeTikzSource(String source) {
  final text = source.trim();
  if (text.isEmpty) return text;

  final lower = text.toLowerCase();
  final hasDocument = lower.contains(r'\begin{document}');
  final hasPicture = lower.contains(r'\begin{tikzpicture}');

  if (hasDocument) {
    // 完整文档：直接交给 TikZJax。
    return text;
  }
  if (hasPicture) {
    return '\\begin{document}\n$text\n\\end{document}';
  }
  return '\\begin{document}\n'
      '\\begin{tikzpicture}\n'
      '$text\n'
      '\\end{tikzpicture}\n'
      '\\end{document}';
}

/// 图表编译 / 渲染失败。
class DiagramRenderException implements Exception {
  DiagramRenderException(this.message);

  final String message;

  @override
  String toString() => message;
}
