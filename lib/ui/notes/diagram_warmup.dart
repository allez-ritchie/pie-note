/// App 进入主界面后，空闲时预热一次图表编译引擎。
///
/// 为什么要在启动时做：首次编译图表的两笔固定开销都与源码无关 ——
///
/// 1. 拉起无头 WebView / worker 并加载 `render.html`（实测 Android 模拟器约
///    1.2 秒）；
/// 2. 渲染页加载 6.8 MB 的 `tikzjax.js`（TeX 引擎，约 1.8 秒）。
///
/// 用户真正打开带 ` ```tikz ` 的笔记时，这两笔会和真实编译（一张电路图约
/// 3 秒）串在一起，界面上就是十几秒的「正在渲染…」。放到启动后的空闲时段
/// 提前付掉，打开笔记时只剩编译本身。
///
/// 代价是常驻一个无头 WebView 的内存。为此留了两道闸：平台没有可用引擎
/// （Linux 无 worker / 无图形会话、iOS / macOS / Web）直接跳过；同一次进程
/// 只预热一次，失败也不再重试。
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

import 'diagram_platform.dart';
import 'diagram_renderer.dart';

bool _warmed = false;

/// 预热引擎；重复调用无副作用。
///
/// [delay] 是刻意的：主界面首帧、笔记列表首屏都要抢主 isolate，把 6.8 MB 的
/// 资源加载压到它们之后，避免拖慢启动。
Future<void> scheduleDiagramWarmUp({
  Duration delay = const Duration(milliseconds: 1200),
}) async {
  if (_warmed) return;
  if (_skipInTest()) return;
  if (probeDiagramEngine() != null) return;
  _warmed = true;
  try {
    await Future<void>.delayed(delay);
    await DiagramRenderer.instance.warmUp();
  } catch (error) {
    // 预热是尽力而为：失败时真正的渲染仍会自己初始化，用户只会看到原来
    // 那条「正在渲染…」的等待。
    if (kDebugMode) debugPrint('[diagram] warm up skipped: $error');
  }
}

/// widget 测试里不预热。
///
/// 两个原因：① 它会在假时钟里留下一个待办计时器，短小用例可能因为
/// 「A Timer is still pending」而失败；② 测试环境没有平台通道，WebView
/// 根本拉不起来，预热只会打一堆无意义的异常日志。
bool _skipInTest() {
  if (kIsWeb) return false;
  return Platform.environment.containsKey('FLUTTER_TEST');
}

/// 测试用：把「已预热」标记复位。
@visibleForTesting
void debugResetDiagramWarmUp() {
  _warmed = false;
}
