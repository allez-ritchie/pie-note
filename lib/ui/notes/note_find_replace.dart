/// 笔记正文的查找与替换（纯文本逻辑，不依赖 widget）。
///
/// 正文是 Markdown 源码：查找应该能找到代码块里的内容，但**替换默认不碰
/// 围栏代码块**（```` ``` ```` / `~~~`）——代码里的标识符、命令示例被替换往往
/// 是误伤，必须由用户显式勾选「代码块内也替换」才生效。
///
/// 这里只负责算出「哪里有匹配」和「批量替换后的正文」，UI 与光标操作在
/// `note_editor_screen.dart` / `note_find_replace_bar.dart` 里完成。
library;

/// 一段围栏代码块在源码中的区间 `[start, end)`（包含围栏行本身）。
class MarkdownCodeBlockRange {
  const MarkdownCodeBlockRange({required this.start, required this.end});

  final int start;
  final int end;

  bool contains(int offset) => offset >= start && offset < end;

  /// 与 `[start, end)` 有重叠即视为代码块内（跨围栏边界的匹配也按代码块处理）。
  bool overlaps(int start, int end) => start < this.end && end > this.start;

  @override
  String toString() => 'MarkdownCodeBlockRange($start, $end)';

  @override
  bool operator ==(Object other) =>
      other is MarkdownCodeBlockRange &&
      other.start == start &&
      other.end == end;

  @override
  int get hashCode => Object.hash(start, end);
}

/// 一处匹配。
class NoteTextMatch {
  const NoteTextMatch({
    required this.start,
    required this.end,
    required this.inCodeBlock,
  });

  /// 匹配在整篇源码中的起始偏移量（含）。
  final int start;

  /// 匹配的结束偏移量（不含）。
  final int end;

  /// 是否落在围栏代码块里（跨边界的匹配也算）。
  final bool inCodeBlock;

  int get length => end - start;

  @override
  String toString() => 'NoteTextMatch($start, $end, code: $inCodeBlock)';

  @override
  bool operator ==(Object other) =>
      other is NoteTextMatch &&
      other.start == start &&
      other.end == end &&
      other.inCodeBlock == inCodeBlock;

  @override
  int get hashCode => Object.hash(start, end, inCodeBlock);
}

/// 批量替换的结果。
class NoteReplaceAllResult {
  const NoteReplaceAllResult({
    required this.text,
    required this.replaced,
    required this.skippedCodeBlocks,
  });

  /// 替换后的正文。
  final String text;

  /// 实际替换的处数。
  final int replaced;

  /// 因为位于代码块内、且未勾选「代码块内也替换」而跳过的处数。
  final int skippedCodeBlocks;
}

/// 围栏代码块扫描结果缓存：编辑器每次按键都可能重算匹配，
/// 正文没变时不必重新扫围栏。
class NoteFindReplace {
  const NoteFindReplace._();

  /// 扫描围栏代码块（``` / ~~~）。
  ///
  /// 规则与 CommonMark 保持足够接近：
  /// - 围栏可以缩进 0~3 个空格，反引号围栏的 info string 里不能再出现反引号；
  /// - 关闭围栏必须与打开围栏同字符、长度不小于打开围栏，且其后只剩空白；
  /// - 未闭合的围栏一直延伸到文末（与 Markdown 渲染的容错一致）。
  ///
  /// 围栏行本身也算代码块区间：替换 `\`\`\`python` 里的语言名同样属于改代码块。
  static List<MarkdownCodeBlockRange> codeBlockRanges(String markdown) {
    if (!markdown.contains('```') && !markdown.contains('~~~')) {
      return const <MarkdownCodeBlockRange>[];
    }
    final ranges = <MarkdownCodeBlockRange>[];
    var lineStart = 0;
    int? openStart;
    String? openChar;
    var openLength = 0;
    final lines = markdown.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final lineEnd = lineStart + line.length;
      final fence = _fencePrefix(line);
      if (openStart == null) {
        if (fence != null) {
          openStart = lineStart;
          openChar = fence.char;
          openLength = fence.length;
        }
      } else if (fence != null &&
          fence.char == openChar &&
          fence.length >= openLength &&
          fence.rest.trim().isEmpty) {
        ranges.add(MarkdownCodeBlockRange(start: openStart, end: lineEnd));
        openStart = null;
        openChar = null;
        openLength = 0;
      }
      lineStart = lineEnd + 1;
    }
    if (openStart != null) {
      ranges.add(
        MarkdownCodeBlockRange(start: openStart, end: markdown.length),
      );
    }
    return ranges;
  }

  /// 查找 [query] 的全部非重叠匹配（区分大小写可选）。
  static List<NoteTextMatch> find(
    String markdown,
    String query, {
    bool caseSensitive = false,
  }) {
    if (query.isEmpty || markdown.isEmpty) return const <NoteTextMatch>[];
    var haystack = markdown;
    var needle = query;
    if (!caseSensitive) {
      final loweredText = markdown.toLowerCase();
      final loweredQuery = query.toLowerCase();
      // 极少数字符（如带附加符号的 İ）转小写会改变长度，偏移量对不上；
      // 这种情况下退回区分大小写，宁可少匹配也不能改错位置。
      if (loweredText.length == markdown.length &&
          loweredQuery.length == query.length) {
        haystack = loweredText;
        needle = loweredQuery;
      } else {
        caseSensitive = true;
      }
    }
    final ranges = codeBlockRanges(markdown);
    final matches = <NoteTextMatch>[];
    var searchFrom = 0;
    while (searchFrom <= haystack.length - needle.length) {
      final found = haystack.indexOf(needle, searchFrom);
      if (found < 0) break;
      final end = found + needle.length;
      matches.add(
        NoteTextMatch(
          start: found,
          end: end,
          inCodeBlock: ranges.any((range) => range.overlaps(found, end)),
        ),
      );
      searchFrom = end;
    }
    return matches;
  }

  /// 批量替换。
  ///
  /// [includeCodeBlocks] 为 false 时，代码块内的匹配保持原样，并计入
  /// [NoteReplaceAllResult.skippedCodeBlocks]，供 UI 明确告诉用户跳过了多少处。
  static NoteReplaceAllResult replaceAll({
    required String text,
    required String query,
    required String replacement,
    bool caseSensitive = false,
    bool includeCodeBlocks = false,
  }) {
    final matches = find(text, query, caseSensitive: caseSensitive);
    if (matches.isEmpty) {
      return NoteReplaceAllResult(
        text: text,
        replaced: 0,
        skippedCodeBlocks: 0,
      );
    }
    final buffer = StringBuffer();
    var cursor = 0;
    var replaced = 0;
    var skipped = 0;
    for (final match in matches) {
      if (match.inCodeBlock && !includeCodeBlocks) {
        skipped++;
        continue;
      }
      buffer
        ..write(text.substring(cursor, match.start))
        ..write(replacement);
      cursor = match.end;
      replaced++;
    }
    buffer.write(text.substring(cursor));
    return NoteReplaceAllResult(
      text: buffer.toString(),
      replaced: replaced,
      skippedCodeBlocks: skipped,
    );
  }

  /// 把当前正文里的一处匹配替换掉，返回 `(新正文, 替换后光标偏移)`。
  ///
  /// 代码块内的匹配在调用方已经拿到用户授权时才会走到这里，因此这里不再判断。
  static ({String text, int caret}) replaceMatch(
    String text,
    NoteTextMatch match,
    String replacement,
  ) {
    final start = match.start.clamp(0, text.length);
    final end = match.end.clamp(start, text.length);
    return (
      text: text.replaceRange(start, end, replacement),
      caret: start + replacement.length,
    );
  }
}

/// 一行开头的围栏信息；不是围栏返回 null。
({String char, int length, String rest})? _fencePrefix(String line) {
  final trimmedLeft = line.trimLeft();
  final indent = line.length - trimmedLeft.length;
  if (indent > 3 || trimmedLeft.isEmpty) return null;
  final char = trimmedLeft[0];
  if (char != '`' && char != '~') return null;
  var length = 0;
  while (length < trimmedLeft.length && trimmedLeft[length] == char) {
    length++;
  }
  if (length < 3) return null;
  final rest = trimmedLeft.substring(length);
  // CommonMark：反引号围栏的 info string 里不允许再出现反引号。
  if (char == '`' && rest.contains('`')) return null;
  return (char: char, length: length, rest: rest);
}
