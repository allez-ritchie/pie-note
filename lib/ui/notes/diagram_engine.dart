import 'package:flutter/foundation.dart';

import 'diagram_backend.dart';
import 'diagram_webview_backend.dart';
import 'diagram_worker_backend.dart';

/// 按当前平台挑一个图表编译后端。
///
/// Linux 用随包分发的 worker 子进程（GTK + WebKitGTK），其余平台用
/// flutter_inappwebview 的常驻无头 WebView。Linux 上即使 worker 缺失也返回
/// [WorkerDiagramBackend]：它的 `isReady` 为 false，UI 会直接显示退化提示，
/// 不需要在这里制造 null。
DiagramBackend createDiagramBackend() {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux) {
    return WorkerDiagramBackend();
  }
  return WebViewDiagramBackend();
}
