import 'dart:io';

import 'package:flutter/foundation.dart';

/// 图表引擎不可用的具体原因。
///
/// 之所以要区分原因而不是一个 bool：Linux 上的「不能用」有三种完全不同的
/// 处置方式（换平台 / 补装运行库 / 换个有图形会话的终端），提示里必须说清
/// 是哪一种，否则用户只能看到一句没用的「暂不支持」。
enum DiagramEngineUnavailable {
  /// 本平台根本没有可用的宿主（iOS、macOS、Web 等）。
  unsupportedPlatform,

  /// Linux：安装包里缺少 `pie_note_diagram_worker`（构建机没装 WebKitGTK
  /// 开发包时，CMake 会跳过它）。
  missingWorker,

  /// Linux：没有 `DISPLAY` / `WAYLAND_DISPLAY`（WebKitGTK 必须有图形会话，
  /// 纯 SSH 终端里跑不起来）。
  missingDisplay,
}

/// worker 可执行文件名，与 `linux/CMakeLists.txt` 里保持一致。
const String diagramWorkerName = 'pie_note_diagram_worker';

/// 渲染页在 bundle 里的相对路径（Flutter 会把 asset 原样铺进 data/）。
const String _relativePagePath =
    'data/flutter_assets/assets/diagrams/render.html';

String? _workerPath;
bool _workerPathResolved = false;

/// 定位 `pie_note_diagram_worker`；找不到返回 null。
///
/// 两种来源：
/// 1. `PIENOTE_DIAGRAM_WORKER` 环境变量（开发 / 测试时指向自己编的二进制）；
/// 2. 与主程序同目录（CMake 把 worker 装在 bundle 根，和 `pie_note` 并排）。
String? resolveDiagramWorkerPath() {
  if (_workerPathResolved) return _workerPath;
  _workerPathResolved = true;
  _workerPath = _locateWorker();
  return _workerPath;
}

String? _locateWorker() {
  final override = Platform.environment['PIENOTE_DIAGRAM_WORKER'];
  if (override != null && override.isNotEmpty) {
    final file = File(override);
    return file.existsSync() ? file.path : null;
  }
  final bundleDir = _bundleDirectory();
  if (bundleDir == null) return null;
  final candidate = File(
    '$bundleDir${Platform.pathSeparator}$diagramWorkerName',
  );
  return candidate.existsSync() ? candidate.path : null;
}

/// 定位渲染页（`assets/diagrams/render.html`，Android / Windows 用的是同一份）；
/// 找不到返回 null。
String? resolveDiagramPagePath() {
  final override = Platform.environment['PIENOTE_DIAGRAM_PAGE'];
  if (override != null && override.isNotEmpty) {
    final file = File(override);
    return file.existsSync() ? file.path : null;
  }
  final bundleDir = _bundleDirectory();
  if (bundleDir == null) return null;
  final candidate = File(
    '$bundleDir${Platform.pathSeparator}'
    '${_relativePagePath.replaceAll('/', Platform.pathSeparator)}',
  );
  return candidate.existsSync() ? candidate.path : null;
}

String? _bundleDirectory() {
  final executable = Platform.resolvedExecutable;
  if (executable.isEmpty) return null;
  return File(executable).parent.path;
}

/// 把绝对路径转成 `file://` URI（路径里的空格 / 中文要转义，worker 走
/// `webkit_web_view_load_uri`，不做本地路径补全）。
String fileUriForPath(String path) => Uri.file(path).toString();

/// 探测图表引擎的不可用原因；可用时返回 null。
///
/// 只在 Linux 上做检测：Android / Windows 走 flutter_inappwebview，编译期即可
/// 确定可用。探测只做文件系统与环境变量判断、不拉起进程，因此可以在
/// `build()` 里同步调用（结果缓存，见 `resetDiagramEngineProbe`）。
DiagramEngineUnavailable? probeDiagramEngine() {
  if (_forcedProbe) return _forcedReason;
  if (kIsWeb) return DiagramEngineUnavailable.unsupportedPlatform;
  switch (defaultTargetPlatform) {
    case TargetPlatform.android:
    case TargetPlatform.windows:
      return null;
    case TargetPlatform.linux:
      if (resolveDiagramWorkerPath() == null ||
          resolveDiagramPagePath() == null) {
        return DiagramEngineUnavailable.missingWorker;
      }
      if (!hasGraphicalSession()) {
        return DiagramEngineUnavailable.missingDisplay;
      }
      return null;
    case TargetPlatform.iOS:
    case TargetPlatform.macOS:
    case TargetPlatform.fuchsia:
      return DiagramEngineUnavailable.unsupportedPlatform;
  }
}

bool _sessionChecked = false;
bool _hasSession = false;

/// 当前进程有没有图形会话（WebKitGTK 需要）。
///
/// Wayland 会话下 `DISPLAY` 通常也在（XWayland），两者任意一个非空即算可用；
/// `DISPLAY` 设了但 X 服务器没起来的情况只能等 worker 自己报错，文件系统层面
/// 看不出来。
bool hasGraphicalSession() {
  if (_sessionChecked) return _hasSession;
  _sessionChecked = true;
  final display = Platform.environment['DISPLAY'];
  final wayland = Platform.environment['WAYLAND_DISPLAY'];
  _hasSession =
      (display != null && display.isNotEmpty) ||
      (wayland != null && wayland.isNotEmpty);
  return _hasSession;
}

bool _forcedProbe = false;
DiagramEngineUnavailable? _forcedReason;

/// 测试用：绕过真实探测，直接假定引擎可用（`null`）或不可用（指定原因）。
///
/// 单元测试跑在宿主机上，`flutter test` 的 `resolvedExecutable` 是 Dart SDK 的
/// 测试壳，既没有 worker 也没有 DISPLAY，真实探测只会返回 `missingWorker`；
/// 想在测试里覆盖三种退化文案，必须能把探测结果钉死。
@visibleForTesting
void debugForceDiagramEngineProbe(DiagramEngineUnavailable? reason) {
  _forcedProbe = true;
  _forcedReason = reason;
}

/// 测试用：撤掉 [debugForceDiagramEngineProbe] 的钉死，恢复真实探测。
@visibleForTesting
void debugClearDiagramEngineProbe() {
  _forcedProbe = false;
  _forcedReason = null;
}

/// 测试用：清空缓存的探测结果（改了环境变量后重新探测）。
@visibleForTesting
void resetDiagramEngineProbe() {
  _workerPath = null;
  _workerPathResolved = false;
  _sessionChecked = false;
  _hasSession = false;
}
