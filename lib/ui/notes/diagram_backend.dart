import 'diagram.dart';
import 'diagram_platform.dart';

/// 图表编译后端：把 `tikz` / `wavedrom` 源码编译成 SVG。
///
/// 两个实现：
/// - [WebViewDiagramBackend]：Android / Windows，进程内的常驻无头 WebView
///   （`flutter_inappwebview`）；
/// - [WorkerDiagramBackend]：Linux，`pie_note_diagram_worker` 子进程里跑同一个
///   `render.html`（GTK + WebKitGTK）。
///
/// 抽成接口是为了让渲染门面（`diagram_renderer.dart`）不认识平台：它只问
/// [isReady] / [unavailableReason]，可用就 [render]。
abstract class DiagramBackend {
  /// 当前环境下能否编译（Linux 上要同时满足：worker 存在、渲染页存在、
  /// 有图形会话）。
  bool get isReady;

  /// 不可用的具体原因；可用时为 null。
  DiagramEngineUnavailable? get unavailableReason;

  /// 编译一条图表源码，返回 SVG 字符串（未做主题 / 字体后处理）。
  ///
  /// TikZ 源码在这里统一补齐为完整 LaTeX 文档（`normalizeTikzSource`），
  /// 两个后端都不该各自再补一遍。
  Future<String> render(DiagramKind kind, String source, {required bool dark});

  /// 提前把引擎准备好（拉起无头 WebView / worker，并让渲染页把 tikzjax.js
  /// 拉进内存），**不**编译任何图表。
  ///
  /// 首次编译的固定开销里，引擎初始化与 6.8MB 的 TeX 引擎加载占大头（实测
  /// Android 模拟器上约 3 秒），且与具体源码无关。App 启动后空闲时调一次，
  /// 用户真正打开带图表的笔记时就能立刻出图。
  ///
  /// 失败不抛异常：预热是尽力而为，真正的编译失败仍由 [render] 报错。
  Future<void> warmUp();

  /// 释放常驻资源（测试 / 退出时使用）。
  Future<void> dispose();
}
