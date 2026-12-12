import 'package:flutter_test/flutter_test.dart';
import 'package:pie_note/ui/notes/note_find_replace.dart';

/// 正文 + 围栏代码块 + 尾部正文的样例。
const String _note =
    '# 标题\n\n正文 hello 世界\n\n'
    '```dart\nhello();\n```\n\n尾部 hello\n';

void main() {
  group('围栏代码块区间', () {
    test('反引号 / 波浪线围栏与 info string 都能识别', () {
      const markdown = '```dart\ncode\n```\n\n~~~yaml\nkey: v\n~~~\n';
      final ranges = NoteFindReplace.codeBlockRanges(markdown);
      expect(ranges, hasLength(2));
      expect(
        markdown.substring(ranges[0].start, ranges[0].end),
        contains('```dart'),
      );
      expect(
        markdown.substring(ranges[0].start, ranges[0].end),
        contains('code'),
      );
      expect(
        markdown.substring(ranges[1].start, ranges[1].end),
        contains('~~~yaml'),
      );
    });

    test('关闭围栏必须同字符且长度不小于打开围栏', () {
      const markdown = '````md\n```\n仍在代码块里\n````\n\n正文\n';
      final ranges = NoteFindReplace.codeBlockRanges(markdown);
      expect(ranges, hasLength(1));
      expect(ranges.single.contains(markdown.indexOf('仍在代码块里')), isTrue);
      expect(ranges.single.contains(markdown.indexOf('正文')), isFalse);
    });

    test('未闭合的围栏一直延伸到文末', () {
      const markdown = '正文\n\n```js\nconsole.log(1);\n\n尾部\n';
      final ranges = NoteFindReplace.codeBlockRanges(markdown);
      expect(ranges, hasLength(1));
      expect(ranges.single.end, markdown.length);
    });

    test('四空格缩进的行不算围栏', () {
      const markdown = '正文\n\n    ```js\n不是围栏\n';
      expect(NoteFindReplace.codeBlockRanges(markdown), isEmpty);
    });
  });

  group('查找', () {
    test('默认不区分大小写，并标出代码块内的匹配', () {
      final matches = NoteFindReplace.find(_note, 'HELLO');
      expect(matches, hasLength(3));
      expect(matches.map((m) => m.inCodeBlock), [false, true, false]);
      expect(matches[0].start, _note.indexOf('hello'));
      expect(_note.substring(matches[1].start, matches[1].end), 'hello');
    });

    test('区分大小写时只命中完全相同的大小写', () {
      const text = 'Hello hello HELLO';
      expect(NoteFindReplace.find(text, 'hello'), hasLength(3));
      expect(
        NoteFindReplace.find(text, 'hello', caseSensitive: true),
        hasLength(1),
      );
      expect(
        NoteFindReplace.find(text, 'Hello', caseSensitive: true),
        hasLength(1),
      );
    });

    test('空查询串没有匹配，也不会死循环', () {
      expect(NoteFindReplace.find(_note, ''), isEmpty);
      expect(NoteFindReplace.find('', 'x'), isEmpty);
    });

    test('非重叠扫描：aaa 里查 aa 只有 1 处', () {
      expect(NoteFindReplace.find('aaa', 'aa'), hasLength(1));
    });
  });

  group('批量替换', () {
    test('默认只替换正文，代码块内的匹配计入跳过数', () {
      final result = NoteFindReplace.replaceAll(
        text: _note,
        query: 'hello',
        replacement: 'hi',
      );
      expect(result.replaced, 2);
      expect(result.skippedCodeBlocks, 1);
      expect(result.text, contains('正文 hi 世界'));
      expect(result.text, contains('尾部 hi'));
      expect(result.text, contains('```dart\nhello();\n```'));
    });

    test('用户显式包含代码块时，代码块里的文本也替换', () {
      final result = NoteFindReplace.replaceAll(
        text: _note,
        query: 'hello',
        replacement: 'hi',
        includeCodeBlocks: true,
      );
      expect(result.replaced, 3);
      expect(result.skippedCodeBlocks, 0);
      expect(result.text, contains('```dart\nhi();\n```'));
      expect(result.text, isNot(contains('hello')));
    });

    test('不区分大小写替换时保留替换文本本身的大小写', () {
      final result = NoteFindReplace.replaceAll(
        text: 'Hello HELLO hello',
        query: 'hello',
        replacement: 'World',
      );
      expect(result.text, 'World World World');
      expect(result.replaced, 3);
    });

    test('只有代码块内有匹配时，正文一个字符都不改', () {
      const text = '正文\n\n```\nneedle\n```\n';
      final result = NoteFindReplace.replaceAll(
        text: text,
        query: 'needle',
        replacement: 'x',
      );
      expect(result.text, text);
      expect(result.replaced, 0);
      expect(result.skippedCodeBlocks, 1);
    });

    test('空查询串 / 无匹配时原样返回', () {
      final empty = NoteFindReplace.replaceAll(
        text: _note,
        query: '',
        replacement: 'x',
      );
      expect(empty.text, _note);
      expect(empty.replaced, 0);
      final missing = NoteFindReplace.replaceAll(
        text: _note,
        query: '不存在',
        replacement: 'x',
      );
      expect(missing.text, _note);
    });
  });

  group('替换单处', () {
    test('返回新正文与替换后的光标偏移', () {
      final match = NoteFindReplace.find(_note, 'hello').first;
      final result = NoteFindReplace.replaceMatch(_note, match, 'hi');
      expect(result.text, contains('正文 hi 世界'));
      expect(result.caret, match.start + 2);
      // 只改一处：代码块与尾部仍是原文。
      expect(result.text, contains('```dart\nhello();\n```'));
      expect(result.text, contains('尾部 hello'));
    });

    test('替换为更长的文本时光标落在替换文本末尾', () {
      final match = NoteFindReplace.find('a needle b', 'needle').single;
      final result = NoteFindReplace.replaceMatch(
        'a needle b',
        match,
        'long replacement',
      );
      expect(result.text, 'a long replacement b');
      expect(
        result.text.substring(result.caret - 11, result.caret),
        'replacement',
      );
    });
  });
}
