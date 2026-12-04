import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'diagram.dart';

/// 图表 SVG 的两级缓存（内存 LRU + 本地磁盘）。
///
/// 缓存键是 `SHA-256(版本 | 图表类型 | 主题 | 源码)`：同一个代码块在亮/暗
/// 主题下会各自缓存一份产物（TikZ 的颜色已经按主题烘焙进 SVG，WaveDrom 用
/// 不同的 skin），因此主题切换不会拿到颜色错误的旧图。
///
/// 磁盘缓存放在应用支持目录的 `diagram_cache/` 下，App 重启后仍然命中，
/// 不需要重新启动 WebView / 编译 TeX 引擎。
class DiagramSvgCache {
  DiagramSvgCache({Future<Directory> Function()? directoryProvider})
    : _directoryProvider = directoryProvider ?? _defaultDirectory;

  static final DiagramSvgCache instance = DiagramSvgCache();

  /// 缓存格式变了（字体注入 / 反色规则 / 渲染方式）就 +1，让旧文件自然失效。
  static const int version = 1;

  static const int _memoryEntryLimit = 24;
  static const int _memoryCharLimit = 6 * 1024 * 1024;
  static const int _diskFileLimit = 96;
  static const int _diskByteLimit = 64 * 1024 * 1024;

  final Future<Directory> Function() _directoryProvider;
  final LinkedHashMap<String, String> _memory = LinkedHashMap();

  int _memoryChars = 0;
  bool _pruned = false;

  static Future<Directory> _defaultDirectory() async {
    final base = await getApplicationSupportDirectory();
    return Directory(p.join(base.path, 'diagram_cache'));
  }

  /// 计算缓存键；[themeKey] 由调用方用亮度 + 实际前景/背景色组成。
  String keyFor({
    required DiagramKind kind,
    required String source,
    required String themeKey,
  }) {
    final digest = sha256.convert(
      utf8.encode('pienote-diagram-v$version|${kind.id}|$themeKey|$source'),
    );
    return digest.toString();
  }

  /// 只看内存（不碰磁盘、不同步 IO）：命中返回 SVG 并刷新 LRU 顺序。
  ///
  /// 给 UI 判断「这一帧能不能直接出图」用——[read] 是异步的，首帧里来不及，
  /// 而图表块必须同步决定显示图表还是转圈。
  String? peek(String key) {
    final cached = _memory.remove(key);
    if (cached == null) return null;
    _memory[key] = cached;
    return cached;
  }

  /// 先查内存，再查磁盘；命中后重新插入内存 LRU。
  Future<String?> read(String key) async {
    final cached = _memory.remove(key);
    if (cached != null) {
      _memory[key] = cached;
      return cached;
    }
    try {
      final file = await _fileFor(key);
      if (!await file.exists()) return null;
      final svg = await file.readAsString();
      if (!_looksLikeSvg(svg)) {
        await file.delete().catchError((_) => file);
        return null;
      }
      _remember(key, svg);
      return svg;
    } catch (_) {
      // 缓存读取失败不能影响正文渲染，按 miss 处理。
      return null;
    }
  }

  /// 写入内存与磁盘。磁盘失败只影响下次冷启动，不影响本次显示。
  Future<void> write(String key, String svg) async {
    _remember(key, svg);
    try {
      final dir = await _directory();
      await dir.create(recursive: true);
      final file = File(p.join(dir.path, '$key.svg'));
      final temp = File(p.join(dir.path, '$key.svg.tmp'));
      await temp.writeAsString(svg, flush: true);
      if (await file.exists()) await file.delete();
      await temp.rename(file.path);
      if (!_pruned) {
        _pruned = true;
        unawaited(_prune(dir));
      }
    } catch (_) {
      // 磁盘写入失败（只读目录、配额不足）时静默降级为内存缓存。
    }
  }

  void _remember(String key, String svg) {
    final previous = _memory.remove(key);
    if (previous != null) _memoryChars -= previous.length;
    _memory[key] = svg;
    _memoryChars += svg.length;
    while (_memory.length > _memoryEntryLimit ||
        _memoryChars > _memoryCharLimit) {
      final oldest = _memory.keys.first;
      final removed = _memory.remove(oldest)!;
      _memoryChars -= removed.length;
    }
  }

  Future<Directory> _directory() {
    return _directoryProvider();
  }

  Future<File> _fileFor(String key) async {
    final dir = await _directory();
    return File(p.join(dir.path, '$key.svg'));
  }

  Future<void> _prune(Directory dir) async {
    try {
      final files = <File>[];
      await for (final entity in dir.list()) {
        if (entity is File && entity.path.endsWith('.svg')) {
          files.add(entity);
        }
      }
      if (files.length <= _diskFileLimit) return;
      final stats = <({File file, DateTime modified, int size})>[];
      var total = 0;
      for (final file in files) {
        final stat = await file.stat();
        total += stat.size;
        stats.add((file: file, modified: stat.modified, size: stat.size));
      }
      stats.sort((a, b) => a.modified.compareTo(b.modified));
      var count = stats.length;
      for (final entry in stats) {
        if (count <= _diskFileLimit && total <= _diskByteLimit) break;
        try {
          await entry.file.delete();
          count--;
          total -= entry.size;
        } catch (_) {
          // 单个文件删不掉就跳过，下次启动再试。
        }
      }
    } catch (_) {
      // 清理失败不影响主流程。
    }
  }

  static bool _looksLikeSvg(String text) =>
      text.length > 16 && text.contains('<svg');
}
