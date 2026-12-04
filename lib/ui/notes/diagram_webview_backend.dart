import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'diagram.dart';
import 'diagram_backend.dart';
import 'diagram_platform.dart';

/// Android / Windows 的图表编译后端：一个不可见的 [HeadlessInAppWebView]。
///
/// 静态资源（TikZJax / WaveDrom / 字体）通过 [InAppLocalhostServer] 从
/// Flutter asset 直接托管，不写临时文件、不联网、不依赖 WebView 的
/// `file://` 权限。
///
/// 生命周期：
/// - 第一次需要编译 TikZ / WaveDrom 时才启动（没有图表的笔记不付这个成本）；
/// - 启动后一直常驻，后续图表复用同一个 WebView（包括已加载的 TikZJax 引擎）；
/// - 所有编译请求串行执行（TikZJax 内部也是串行队列；串行还能避免 WaveDrom
///   多个 SVG 的 DOM id 互相污染）。
///
/// Linux 没有 WebView 实现，走 `diagram_worker_backend.dart`。
class WebViewDiagramBackend implements DiagramBackend {
  WebViewDiagramBackend();

  static const String _resultHandler = 'pieNoteResult';
  static const String _assetRoot = 'assets/diagrams/';

  HeadlessInAppWebView? _webView;
  InAppWebViewController? _controller;
  InAppLocalhostServer? _server;
  int _port = 0;

  Future<void>? _initialization;
  Future<void> _tail = Future.value();

  /// 已经 [dispose]：预热等后台任务要在入口就放弃，避免关掉之后又被拉起来。
  bool _disposed = false;

  /// 每次编译一个 slot；**成功与失败都通过值传递**。
  ///
  /// 不用 `Completer.completeError`：平台通道回调所在的 zone 会把
  /// `completeError` 的异常顺带当成「未捕获异步错误」上报（真机上表现为
  /// 日志里多一条 Unhandled Exception，测试里直接判失败）。改成一个普通的
  /// 结果对象，Dart 侧再用它决定 return 还是 throw。
  final Map<int, Completer<_DiagramResult>> _pending =
      <int, Completer<_DiagramResult>>{};
  int _nextRequestId = 0;

  @override
  bool get isReady => probeDiagramEngine() == null;

  @override
  DiagramEngineUnavailable? get unavailableReason => probeDiagramEngine();

  /// 编译一条图表源码，返回 SVG 字符串（未做主题/字体后处理）。
  @override
  Future<String> render(
    DiagramKind kind,
    String source, {
    required bool dark,
  }) {
    final reason = probeDiagramEngine();
    if (reason != null) {
      throw DiagramRenderException('当前平台没有可用的图表引擎（$reason）');
    }
    return _enqueue(() async {
      await _ensureReady();
      final controller = _controller;
      if (controller == null) {
        throw DiagramRenderException('图表引擎尚未就绪');
      }

      // TikZJax 只编译完整 LaTeX 文档，用户写在笔记里的往往是裸图形命令或
      // 只有 tikzpicture 环境；这里统一补齐，避免把「写法不完整」误报成语法错误。
      final payload = kind == DiagramKind.tikz
          ? normalizeTikzSource(source)
          : source;

      final id = ++_nextRequestId;
      final completer = Completer<_DiagramResult>();
      _pending[id] = completer;

      // 必须在调用 JS **之前**就挂上监听（`.timeout()` 会立即订阅）：
      // 源码语法错误时 JS 侧是同步抛出并立刻回调的，结果可能比
      // `evaluateJavascript` 自己返回得还早；那时若 completer 还没有监听者，
      // `completeError` 会变成「无人处理的异步异常」直接打到 zone 上
      // （表现为运行日志里的 Unhandled Exception，且在测试里会直接判失败）。
      final timeout = kind == DiagramKind.tikz
          ? const Duration(seconds: 180)
          : const Duration(seconds: 45);

      final script =
          'window.PieNoteDiagrams.render('
          '$id, ${jsonEncode(kind.id)}, ${jsonEncode(payload)}, '
          '${dark ? 'true' : 'false'});';
      try {
        await controller.evaluateJavascript(source: script);
      } catch (error) {
        // 注入脚本本身失败（WebView 已销毁等）：结果用值的形式交回，
        // 让下面统一的 await 路径处理，不再二次抛出。
        _pending.remove(id);
        if (!completer.isCompleted) {
          completer.complete(_DiagramResult.failure(error.toString()));
        }
      }

      final _DiagramResult outcome;
      try {
        outcome = await completer.future.timeout(timeout);
      } on TimeoutException {
        _pending.remove(id);
        throw DiagramRenderException(
          kind == DiagramKind.tikz ? 'TikZ 编译超时' : 'WaveDrom 渲染超时',
        );
      }
      final svg = outcome.svg;
      if (svg != null) return svg;
      throw DiagramRenderException(outcome.error ?? '图表编译失败');
    });
  }

  Future<T> _enqueue<T>(Future<T> Function() task) {
    final completer = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        completer.complete(await task());
      } catch (error, stack) {
        completer.completeError(error, stack);
      }
    });
    return completer.future;
  }

  /// 预热：拉起 WebView 并让渲染页把 `tikzjax.js` 拉进来，不编译图表。
  ///
  /// 预热与真正的编译共用同一条串行队列，所以不会和 [render] 抢页面；
  /// 预热失败也不影响后续渲染（下次渲染会重新走完整的初始化）。
  @override
  Future<void> warmUp() async {
    if (_disposed) return;
    try {
      await _enqueue(() async {
        await _ensureReady();
        final controller = _controller;
        if (controller == null) return;
        // `warm()` 在页面里是同步返回 Promise 的，失败也在页面内吞掉。
        await controller.evaluateJavascript(
          source: 'window.PieNoteDiagrams && window.PieNoteDiagrams.warm ? '
              'window.PieNoteDiagrams.warm() : null;',
        );
      });
    } catch (error) {
      if (kDebugMode) debugPrint('[diagram] warmUp failed: $error');
    }
  }

  Future<void> _ensureReady() {
    return _initialization ??= _initialize();
  }

  Future<void> _initialize() async {
    try {
      await _startServer();
      await _startWebView();
    } catch (_) {
      await _disposeResources();
      rethrow;
    }
  }

  Future<void> _startServer() async {
    Object? lastError;
    for (var attempt = 0; attempt < 3; attempt++) {
      final port = await _pickFreePort();
      final server = InAppLocalhostServer(
        documentRoot: _assetRoot,
        directoryIndex: 'render.html',
        port: port,
      );
      try {
        // 默认实现绑定失败时 Completer 不会完成，因此必须有超时兜底。
        await server.start().timeout(const Duration(seconds: 6));
        _server = server;
        _port = port;
        return;
      } catch (error) {
        lastError = error;
        try {
          await server.close();
        } catch (_) {
          // 绑定失败的 server 可能没有可关闭的实例，忽略。
        }
      }
    }
    throw DiagramRenderException('无法启动图表本地服务器：$lastError');
  }

  Future<int> _pickFreePort() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return port;
  }

  Future<void> _startWebView() async {
    final loaded = Completer<void>();
    final webView = HeadlessInAppWebView(
      initialSize: const Size(1024, 800),
      initialUrlRequest: URLRequest(
        url: WebUri('http://127.0.0.1:$_port/render.html'),
      ),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        transparentBackground: true,
        allowFileAccess: false,
        allowContentAccess: false,
        disableContextMenu: true,
        supportZoom: false,
        mediaPlaybackRequiresUserGesture: true,
        isInspectable: kDebugMode,
      ),
      onWebViewCreated: (controller) {
        _controller = controller;
        controller.addJavaScriptHandler(
          handlerName: _resultHandler,
          callback: _onJavaScriptResult,
        );
      },
      onLoadStop: (controller, url) {
        if (!loaded.isCompleted) loaded.complete();
      },
      onReceivedError: (controller, request, error) {
        if (request.isForMainFrame == true && !loaded.isCompleted) {
          loaded.completeError(
            DiagramRenderException('图表渲染页加载失败：${error.description}'),
          );
        }
      },
      onConsoleMessage: (controller, message) {
        if (kDebugMode) {
          debugPrint('[diagram] ${message.message}');
        }
      },
    );

    try {
      await webView.run();
      _webView = webView;
      await loaded.future.timeout(const Duration(seconds: 30));
    } catch (error) {
      await webView.dispose().catchError((_) {});
      throw DiagramRenderException('图表 WebView 启动失败：$error');
    }
  }

  /// JS 侧 `flutter_inappwebview.callHandler('pieNoteResult', id, ok, svg, err)`。
  dynamic _onJavaScriptResult(List<dynamic> arguments) {
    if (arguments.length < 4) return null;
    final id = _asInt(arguments[0]);
    if (id == null) return null;
    final completer = _pending.remove(id);
    if (completer == null || completer.isCompleted) return null;

    final ok = arguments[1] == true || arguments[1] == 'true' || arguments[1] == 1;
    final svg = arguments[2]?.toString() ?? '';
    final error = arguments[3]?.toString() ?? '';
    if (ok && svg.contains('<svg')) {
      completer.complete(_DiagramResult.success(svg));
    } else {
      completer.complete(
        _DiagramResult.failure(error.isEmpty ? '图表编译失败' : error),
      );
    }
    return null;
  }

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  Future<void> _disposeResources() async {
    final webView = _webView;
    _webView = null;
    _controller = null;
    if (webView != null) {
      try {
        await webView.dispose();
      } catch (_) {
        // 初始化失败路径上 WebView 可能只创建了一半。
      }
    }
    final server = _server;
    _server = null;
    if (server != null) {
      try {
        await server.close();
      } catch (_) {
        // 忽略关闭失败。
      }
    }
  }

  /// 释放常驻 WebView 与本地服务器（测试 / 退出时使用）。
  @override
  Future<void> dispose() async {
    _disposed = true;
    for (final completer in _pending.values) {
      if (!completer.isCompleted) {
        completer.complete(_DiagramResult.failure('图表引擎已关闭'));
      }
    }
    _pending.clear();
    await _disposeResources();
    _initialization = null;
    _tail = Future.value();
  }
}

/// 一次编译的结果：成功时带 SVG，失败时带原因。
///
/// 之所以不直接 `completeError`，见 [WebViewDiagramBackend._pending] 的注释：
/// 平台通道回调所在 zone 会把 completeError 额外上报成未捕获异常。
@immutable
class _DiagramResult {
  const _DiagramResult._(this.svg, this.error);

  factory _DiagramResult.success(String svg) => _DiagramResult._(svg, null);

  factory _DiagramResult.failure(String error) => _DiagramResult._(null, error);

  final String? svg;
  final String? error;
}
