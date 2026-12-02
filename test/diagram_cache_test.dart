import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pie_note/ui/notes/diagram.dart';
import 'package:pie_note/ui/notes/diagram_cache.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pie_note_diagram_cache_test_');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  DiagramSvgCache cache() =>
      DiagramSvgCache(directoryProvider: () async => dir);

  test('缓存键是 64 位十六进制，且区分主题与源码', () {
    final c = cache();
    final light = c.keyFor(
      kind: DiagramKind.tikz,
      source: r'\draw (0,0) -- (1,1);',
      themeKey: 'light',
    );
    final dark = c.keyFor(
      kind: DiagramKind.tikz,
      source: r'\draw (0,0) -- (1,1);',
      themeKey: 'dark',
    );
    final other = c.keyFor(
      kind: DiagramKind.tikz,
      source: r'\draw (0,0) -- (2,2);',
      themeKey: 'light',
    );
    expect(light, matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(light, isNot(dark));
    expect(light, isNot(other));
  });

  test('写入后内存与磁盘都能命中', () async {
    final c = cache();
    final key = c.keyFor(
      kind: DiagramKind.wavedrom,
      source: '{"signal":[]}',
      themeKey: 'dark',
    );
    await c.write(key, '<svg width="10" height="10"></svg>');

    expect(await c.read(key), contains('<svg'));
    expect(await File(p.join(dir.path, '$key.svg')).exists(), isTrue);

    // 新实例只能走磁盘。
    final second = cache();
    expect(await second.read(key), contains('<svg'));
  });

  test('损坏的磁盘缓存按 miss 处理', () async {
    final c = cache();
    final key = c.keyFor(
      kind: DiagramKind.tikz,
      source: 'x',
      themeKey: 'light',
    );
    await File(p.join(dir.path, '$key.svg')).writeAsString('not an svg');
    final other = cache();
    expect(await other.read(key), isNull);
  });

  test('未命中返回 null', () async {
    final c = cache();
    expect(
      await c.read('0' * 64),
      isNull,
    );
  });
}
