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

/// 图表编译 / 渲染失败。
class DiagramRenderException implements Exception {
  DiagramRenderException(this.message);

  final String message;

  @override
  String toString() => message;
}
