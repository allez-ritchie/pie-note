import 'package:flutter/material.dart';

import 'diagram.dart';
import 'diagram_backend.dart';
import 'diagram_cache.dart';
import 'diagram_engine.dart';
import 'diagram_svg.dart';

/// 图表渲染门面：缓存 → 后端编译（WebView / worker）→ 字体 / 主题后处理 →
/// 回写缓存。
///
/// 同一份源码 + 主题的并发请求会共享同一个 Future，避免一屏里重复的公式
/// 同时去排队编译。
class DiagramRenderer {
  DiagramRenderer({
    DiagramBackend? backend,
    DiagramSvgCache? cache,
  }) : _engine = backend ?? createDiagramBackend(),
       _cache = cache ?? DiagramSvgCache.instance;

  static final DiagramRenderer instance = DiagramRenderer();

  final DiagramBackend _engine;
  final DiagramSvgCache _cache;
  final Map<String, Future<String>> _inflight = <String, Future<String>>{};

  /// 当前主题下该图表的缓存键（也用于 UI 判断是否必须显示编译中的提示）。
  String cacheKey(DiagramKind kind, String source, ThemeData theme) {
    return _cache.keyFor(
      kind: kind,
      source: source,
      themeKey: _themeKey(kind, theme),
    );
  }

  /// 同步查内存缓存：命中就返回 SVG，未命中返回 null。
  ///
  /// 图表块用它决定「要不要显示转圈」：同一会话里重开同一篇笔记时，内存里
  /// 已经有产物，就没必要再闪一下「正在渲染…」。
  String? peekCached(DiagramKind kind, String source, ThemeData theme) {
    return _cache.peek(cacheKey(kind, source, theme));
  }

  /// 预热编译引擎（拉起无头 WebView / worker、预载 TeX 引擎），不编译图表。
  ///
  /// App 启动后空闲时调一次即可：首次打开带图表的笔记能省掉约 3 秒的引擎
  /// 冷启动（实测 Android 模拟器）。失败静默，真正的渲染错误仍由 [render] 报。
  Future<void> warmUp() => _engine.warmUp();

  Future<String> render(
    DiagramKind kind,
    String source,
    ThemeData theme,
  ) {
    final key = cacheKey(kind, source, theme);
    final existing = _inflight[key];
    if (existing != null) return existing;

    final future = _renderAndCache(kind, source, theme, key);
    _inflight[key] = future;
    // 用 then 而不是 whenComplete 登记清理：`whenComplete` 返回的是一个**派生
    // Future**，直接丢掉它会让失败也走一遍未监听的错误通道（运行时打印
    // "Unhandled Exception" 并通过 zone 抛给上层）。这里成功 / 失败都清掉
    // in-flight，否则同一个坏图表会永远复用失败结果。
    future.then<void>(
      // 注意这里必须是「块体 + 不返回值」：`_inflight.remove(key)` 的返回值
      // 就是 `future` 自己，直接当返回值会被 then 扁平化成「等待这个失败的
      // Future」，于是失败又被扔进没人监听的通道（运行时会打印未处理异常）。
      (_) {
        _inflight.remove(key);
      },
      onError: (Object error, StackTrace stack) {
        _inflight.remove(key);
      },
    );
    return future;
  }

  Future<String> _renderAndCache(
    DiagramKind kind,
    String source,
    ThemeData theme,
    String key,
  ) async {
    final cached = await _cache.read(key);
    if (cached != null) return cached;

    if (!_engine.isReady) {
      throw DiagramRenderException(
        'unsupported-platform:${_engine.unavailableReason?.name ?? ''}',
      );
    }

    final raw = await _engine.render(
      kind,
      source,
      dark: theme.brightness == Brightness.dark,
    );

    String svg = raw;
    if (kind == DiagramKind.tikz) {
      final fontFaces = await FontFaceCatalog.instance.cssFor(raw);
      svg = injectSvgFontFaces(svg, fontFaces);
      // TikZJax 固定输出黑线黑字；在深色主题下必须换成当前前景色，否则整张图
      // 看不见。颜色烘焙进缓存，所以缓存键里也带上实际颜色。
      svg = recolorTikzSvg(
        svg,
        foreground: theme.colorScheme.onSurface,
        background: theme.colorScheme.surfaceContainerHighest,
      );
    } else {
      // WaveDrom 的画布底色是硬编码的白色矩形，深色皮肤只把文字变白，
      // 不替换就会「白底白字」。这里统一换成当前主题的图表底色。
      svg = recolorWaveDromBackground(
        svg,
        background: theme.colorScheme.surfaceContainerHighest,
      );
    }

    await _cache.write(key, svg);
    return svg;
  }

  String _themeKey(DiagramKind kind, ThemeData theme) {
    final dark = theme.brightness == Brightness.dark;
    final mode = dark ? 'dark' : 'light';
    final background = colorToSvgHex(theme.colorScheme.surfaceContainerHighest);
    // 两种图表都把颜色烘焙进了 SVG：TikZ 换前景 + 背景，WaveDrom 只换背景，
    // 因此缓存键必须带上实际颜色，否则换主题后会拿到旧配色的产物。
    if (kind != DiagramKind.tikz) return '$mode|$background';
    return '$mode|${colorToSvgHex(theme.colorScheme.onSurface)}|$background';
  }
}
