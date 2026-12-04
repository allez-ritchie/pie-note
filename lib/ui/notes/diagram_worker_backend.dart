import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'diagram.dart';
import 'diagram_backend.dart';
import 'diagram_platform.dart';

/// Linux 的图表编译后端：把编译工作丢给 `pie_note_diagram_worker` 子进程。
///
/// 为什么是独立进程而不是进程内插件：TikZ 的 TeX 引擎（WASM）与 WebKit 的
/// web process 都有把宿主拖崩的先例，做成子进程后最坏情况只是 worker 退出，
/// 主窗口不受影响，下一次渲染自动重新拉起；没有图表笔记的用户也永远不会
/// 启动它（首次 [render] 才启动）。
///
/// 协议（与 `linux/diagram_worker/main.cc` 严格对应，二进制安全）：
///
/// ```text
/// stdin : "REQ <id> <kind> <dark> <byteLen>\n" + <byteLen 字节 UTF-8 源码> + "\n"
/// stdout: "RES <id> <ok> <byteLen>\n" + <byteLen 字节载荷> + "\n"
///         "READY\n"（渲染页加载完成）/ "FATAL <原因>\n" / "LOG <text>\n"
/// ```
///
/// 帧头是 ASCII 行，载荷是长度前缀的原始字节：SVG 里满是引号和反斜杠，
/// 用 JSON 包一层既慢又容易在转义上出错。
class WorkerDiagramBackend implements DiagramBackend {
  WorkerDiagramBackend();

  /// 编译超时。TikZ 首次要加载 TeX 引擎（十几秒），之后走缓存；
  /// 这里与 Android 侧保持一致。
  static const Duration _tikzTimeout = Duration(seconds: 180);
  static const Duration _waveDromTimeout = Duration(seconds: 45);
  static const Duration _readyTimeout = Duration(seconds: 60);

  Process? _process;
  Future<void>? _starting;
  bool _ready = false;
  bool _disposed = false;

  final List<int> _buffer = <int>[];
  int _nextRequestId = 0;
  Future<void> _tail = Future.value();

  /// 已发出、还没收到结果的请求。
  final Map<int, Completer<String>> _pending = <int, Completer<String>>{};

  @override
  bool get isReady => probeDiagramEngine() == null;

  @override
  DiagramEngineUnavailable? get unavailableReason => probeDiagramEngine();

  @override
  Future<String> render(
    DiagramKind kind,
    String source, {
    required bool dark,
  }) {
    if (_disposed) {
      throw DiagramRenderException('图表引擎已关闭');
    }
    final reason = probeDiagramEngine();
    if (reason != null) {
      throw DiagramRenderException(_describeUnavailable(reason));
    }
    return _enqueue(() => _renderNow(kind, source, dark));
  }

  /// 串行执行：worker 内部本来就是单线程队列（GTK 主循环 + 单个 WebView），
  /// 在 Dart 侧也串起来可以保证请求顺序稳定、队列不至于无限增长。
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

  /// 预热：把 worker 子进程提前拉起来（GTK + WebKitGTK 的启动成本）。
  ///
  /// Linux 上的渲染页同样懒加载 tikzjax.js，但补协议会让 worker 与主程序版本
  /// 强绑；这里只做进程启动这一笔确定性收益，失败静默。
  @override
  Future<void> warmUp() async {
    if (_disposed) return;
    if (probeDiagramEngine() != null) return;
    try {
      await _enqueue(() => _ensureStarted());
    } catch (error) {
      if (kDebugMode) debugPrint('[diagram] warmUp failed: $error');
    }
  }

  Future<String> _renderNow(DiagramKind kind, String source, bool dark) async {
    await _ensureStarted();
    final process = _process;
    if (process == null) {
      throw DiagramRenderException('图表编译进程尚未启动');
    }

    // TikZJax 只认完整 LaTeX 文档，补齐统一在后端做（Android 侧同理）。
    final payload = kind == DiagramKind.tikz
        ? normalizeTikzSource(source)
        : source;
    final bytes = utf8.encode(payload);

    final id = ++_nextRequestId;
    final completer = Completer<String>();
    _pending[id] = completer;

    try {
      process.stdin.add(
        ascii.encode('REQ $id ${kind.id} ${dark ? 1 : 0} ${bytes.length}\n'),
      );
      process.stdin.add(bytes);
      process.stdin.add(const <int>[0x0a]);
      await process.stdin.flush();
    } catch (error) {
      _pending.remove(id);
      throw DiagramRenderException('无法把图表源码写给编译进程：$error');
    }

    final timeout = kind == DiagramKind.tikz ? _tikzTimeout : _waveDromTimeout;
    try {
      return await completer.future.timeout(timeout);
    } on TimeoutException {
      _pending.remove(id);
      // 超时说明 worker 卡住了（TeX 死循环等）：杀掉重建，别让它占着内存。
      await _killProcess();
      throw DiagramRenderException(
        kind == DiagramKind.tikz ? 'TikZ 编译超时' : 'WaveDrom 渲染超时',
      );
    }
  }

  Future<void> _ensureStarted() {
    if (_ready && _process != null) return Future.value();
    return _starting ??= _start();
  }

  Future<void> _start() async {
    final workerPath = resolveDiagramWorkerPath();
    final pagePath = resolveDiagramPagePath();
    if (workerPath == null) {
      _starting = null;
      throw DiagramRenderException(
        '安装包里缺少 $diagramWorkerName，无法渲染图表',
      );
    }
    if (pagePath == null) {
      _starting = null;
      throw DiagramRenderException('找不到图表渲染页（assets/diagrams/render.html）');
    }

    final readySignal = Completer<void>();
    _readySignal = readySignal;

    Process process;
    try {
      process = await Process.start(
        workerPath,
        <String>[fileUriForPath(pagePath)],
        // 让 worker 的原生报警直接进 stderr；主 App 的日志里能看到。
        environment: <String, String>{
          if (kDebugMode) 'PIENOTE_DIAGRAM_DEBUG': '1',
        },
      );
    } catch (error) {
      _starting = null;
      throw DiagramRenderException('无法启动图表编译进程：$error');
    }

    _process = process;
    _buffer.clear();

    process.stdout.listen(_onStdout, onError: (Object error) {
      debugPrint('[diagram-worker] stdout: $error');
    });
    // worker 的库日志（GTK / WebKit / TeX）走 stderr，只在调试时转出来。
    process.stderr.listen((List<int> chunk) {
      if (!kDebugMode) return;
      final text = utf8.decode(chunk, allowMalformed: true).trimRight();
      if (text.isNotEmpty) debugPrint('[diagram-worker] $text');
    });
    unawaited(
      process.exitCode.then((int code) {
        _onProcessExit(code);
      }),
    );

    try {
      await readySignal.future.timeout(_readyTimeout);
    } on TimeoutException {
      await _killProcess();
      _starting = null;
      throw DiagramRenderException('图表编译进程启动超时（渲染页未加载完成）');
    }
    _ready = true;
  }

  Completer<void>? _readySignal;

  void _onProcessExit(int code) {
    final wasExpected = _disposed;
    _process = null;
    _ready = false;
    _starting = null;
    final signal = _readySignal;
    _readySignal = null;
    if (signal != null && !signal.isCompleted) {
      signal.completeError(
        DiagramRenderException('图表编译进程已退出（退出码 $code）'),
      );
    }
    // 进程没了，所有在途请求都不可能再有结果。
    final pending = List<Completer<String>>.of(_pending.values);
    _pending.clear();
    for (final completer in pending) {
      if (!completer.isCompleted) {
        completer.completeError(
          DiagramRenderException('图表编译进程已退出（退出码 $code）'),
        );
      }
    }
    if (!wasExpected) {
      debugPrint('[diagram-worker] 进程退出，退出码 $code（下次渲染会重新启动）');
    }
  }

  void _onStdout(List<int> chunk) {
    _buffer.addAll(chunk);
    while (true) {
      final newline = _buffer.indexOf(0x0a);
      if (newline < 0) return;
      final header = ascii.decode(_buffer.sublist(0, newline), allowInvalid: true);

      if (header == 'READY') {
        _buffer.removeRange(0, newline + 1);
        final signal = _readySignal;
        if (signal != null && !signal.isCompleted) signal.complete();
        continue;
      }
      if (header.startsWith('LOG ')) {
        _buffer.removeRange(0, newline + 1);
        debugPrint('[diagram-worker] ${header.substring(4)}');
        continue;
      }
      if (header.startsWith('FATAL ')) {
        _buffer.removeRange(0, newline + 1);
        final message = header.substring(6);
        final signal = _readySignal;
        if (signal != null && !signal.isCompleted) {
          signal.completeError(DiagramRenderException(message));
        }
        debugPrint('[diagram-worker] $message');
        continue;
      }

      final parts = header.split(' ');
      if (parts.length != 4 || parts[0] != 'RES') {
        // 坏帧：丢掉这一行，别把整个流卡死。
        _buffer.removeRange(0, newline + 1);
        continue;
      }
      final id = int.tryParse(parts[1]);
      final ok = parts[2] == '1';
      final length = int.tryParse(parts[3]);
      if (id == null || length == null || length < 0) {
        _buffer.removeRange(0, newline + 1);
        continue;
      }
      // 帧尾还要一个 '\n'，所以需要 length + 1 字节。
      if (_buffer.length < newline + 1 + length + 1) return; // 载荷还没到齐

      final payload = _buffer.sublist(newline + 1, newline + 1 + length);
      _buffer.removeRange(0, newline + 1 + length + 1);

      final completer = _pending.remove(id);
      if (completer == null || completer.isCompleted) continue;
      final text = _decode(payload);
      if (ok && text.contains('<svg')) {
        completer.complete(text);
      } else {
        completer.completeError(
          DiagramRenderException(text.isEmpty ? '图表编译失败' : text),
        );
      }
    }
  }

  /// worker 发回来的一定是 UTF-8；万一某个字节序列坏了也不要整条请求失败
  /// （TeX 日志里偶尔混进半截多字节字符）。
  static String _decode(List<int> bytes) =>
      utf8.decode(bytes, allowMalformed: true);

  Future<void> _killProcess() async {
    final process = _process;
    _process = null;
    _ready = false;
    if (process == null) return;
    process.kill(ProcessSignal.sigkill);
    try {
      // 关闭 stdin 让 worker 自己退；杀不掉就等退出码。
      await process.stdin.close().catchError((_) {});
    } catch (_) {
      // 进程可能已经死了，忽略。
    }
    await process.exitCode.timeout(
      const Duration(seconds: 3),
      onTimeout: () => -1,
    );
  }

  static String _describeUnavailable(DiagramEngineUnavailable reason) {
    switch (reason) {
      case DiagramEngineUnavailable.missingWorker:
        return '安装包里缺少 $diagramWorkerName，无法渲染图表';
      case DiagramEngineUnavailable.missingDisplay:
        return '当前没有图形会话（DISPLAY / WAYLAND_DISPLAY 为空），无法渲染图表';
      case DiagramEngineUnavailable.unsupportedPlatform:
        return '当前平台没有可用的图表引擎';
    }
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    for (final completer in _pending.values) {
      if (!completer.isCompleted) {
        completer.completeError(DiagramRenderException('图表引擎已关闭'));
      }
    }
    _pending.clear();
    await _killProcess();
    _starting = null;
    _tail = Future.value();
  }
}
