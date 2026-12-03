import 'diagram_platform.dart';

/// 由后台无头 WebView 编译的图表类型。
enum DiagramKind {
  /// TikZ：完整 LaTeX 文档，经 TikZJax（TeX → WASM → SVG）编译。
  tikz,

  /// WaveDrom：数字时序图，源码是 JSON5。
  wavedrom;

  String get id => name;

  /// 角标文字与缓存命名都用它。
  String get label => name;
}

/// info string 是否为 TikZ（大小写不敏感，容忍 `{tikz}` 写法）。
bool isTikzLanguage(String language) {
  final normalized = language.trim().toLowerCase();
  return normalized == 'tikz' || normalized == '{tikz}';
}

/// info string 是否为 WaveDrom。
///
/// WaveDrom 的官方写法是 ` ```wavedrom `，这里额外接受 `wave` 与
/// `wavedrom-json` 两个常见别名，方便从其它笔记软件迁入。
bool isWaveDromLanguage(String language) {
  final normalized = language.trim().toLowerCase();
  return normalized == 'wavedrom' ||
      normalized == '{wavedrom}' ||
      normalized == 'wave' ||
      normalized == '{wave}' ||
      normalized == 'wavedrom-json';
}

/// 当前平台是否能渲染 TikZ / WaveDrom。
///
/// 两种宿主：Android / Windows 用 flutter_inappwebview 的常驻无头 WebView；
/// Linux 用随包分发的 `pie_note_diagram_worker` 子进程（GTK + WebKitGTK，
/// 见 `diagram_platform.dart`）。iOS / macOS / Web 没有宿主。
///
/// 具体的不可用原因（缺 worker / 没有图形会话）用 [DiagramEngineUnavailable]
/// 表达，UI 据此给出可操作的提示，而不是笼统的「不支持」。
bool get isDiagramEngineSupported => probeDiagramEngine() == null;

/// 引擎已经替用户写好的「文档外壳」，出现在源码里必须去掉。
///
/// TikZJax 的预加载 TeX 格式里**已经**执行过 `\documentclass`，再把用户源码整体
/// 当 input.tex 执行一遍，因此：
///
/// - `\documentclass` / `\documentstyle` 会直接触发
///   `! LaTeX Error: Two \documentclass or \documentstyle commands.` 而中止编译。
///   这两个命令在 Obsidian / Overleaf / 论文模板里几乎必然出现，属于「习惯写法」
///   而不是语法错误，必须由客户端剥掉；
/// - `standalone` / `preview` 只负责把页面裁剪到内容大小，TikZJax 输出的 SVG
///   本来就按内容裁剪，留着没有意义；
/// - `inputenc` / `fontenc` / `lmodern` / `microtype` 在引擎固定的 UTF-8 + Computer
///   Modern 环境下是空操作，而引擎并没有内置这些 .sty，留着只会报
///   `! LaTeX Error: File `xxx.sty' not found.`。
const Set<String> _shellPackages = <String>{
  'standalone',
  'preview',
  'inputenc',
  'fontenc',
  'lmodern',
  'microtype',
};

// `\documentclass[border=10pt]{standalone}` / `\documentstyle{article}`
final RegExp _documentClassPattern = RegExp(
  r'^\s*\\(?:documentclass|documentstyle)\b',
);

// `\usepackage[选项]{a,b}`：选项与包名分开取，剥掉外壳包时要能保留剩余包名与选项。
final RegExp _usepackagePattern = RegExp(
  r'^\s*\\usepackage\s*(\[[^\]]*\])?\s*\{([^}]*)\}',
);

/// 没有 `\begin{document}` 时，靠这个判断开头的哪几行属于导言区。
///
/// 只认「以某条导言命令开头」的行，遇到第一条图形命令就停：这样
/// `\usepackage{amsmath}` 之类写在图形命令前面的片段会被抬到 document 之前，
/// 而 `\draw` / `\node` 一句都不会被误当成导言区（它们的 `\draw` 不在集合里）。
final RegExp _preambleLinePattern = RegExp(
  r'^\s*\\(?:'
  r'documentclass|documentstyle|usepackage|RequirePackage|PassOptionsToPackage|'
  r'usetikzlibrary|usecolortheme|usetheme|tikzset|tikzstyle|pgfplotsset|'
  r'ctikzset|ctikzsetup|definecolor|colorlet|def|let|newcommand|renewcommand|'
  r'providecommand|DeclareMathOperator|DeclareMathSymbol|DeclareSymbolFont|'
  r'newenvironment|renewenvironment|setlength|addtolength|pgfmathsetmacro|'
  r'pgfmathdeclarefunction|makeatletter|makeatother|newif|hypersetup|graphicspath'
  r')\b',
);

/// 需要 amsmath 才有定义的数学命令 / 环境（`\text` 是最常被踩到的那个）。
final List<String> _amsmathMarkers = <String>[
  r'\text{',
  r'\textnormal{',
  r'\textup{',
  r'\textmd{',
  r'\dfrac',
  r'\tfrac',
  r'\cfrac',
  r'\binom',
  r'\boxed',
  r'\overset',
  r'\underset',
  r'\substack',
  r'\operatorname',
  r'\DeclareMathOperator',
  r'\intertext',
  r'\begin{cases}',
  r'\begin{align}',
  r'\begin{aligned}',
  r'\begin{gather}',
  r'\begin{gathered}',
  r'\begin{split}',
  r'\begin{multline}',
  r'\begin{matrix}',
  r'\begin{pmatrix}',
  r'\begin{bmatrix}',
  r'\begin{vmatrix}',
  r'\begin{smallmatrix}',
];

/// 需要 amssymb（含 amsfonts）才有定义的符号。
final List<String> _amssymbMarkers = <String>[
  r'\mathbb',
  r'\mathfrak',
  r'\varnothing',
  r'\nexists',
  r'\leqslant',
  r'\geqslant',
  r'\nleq',
  r'\ngeq',
  r'\nsubseteq',
  r'\nsupseteq',
  r'\subsetneq',
  r'\supsetneq',
  r'\lesssim',
  r'\gtrsim',
  r'\precsim',
  r'\succsim',
  r'\therefore',
  r'\because',
  r'\checkmark',
  r'\blacksquare',
  r'\pitchfork',
  r'\varkappa',
  r'\digamma',
  r'\beth',
  r'\gimel',
  r'\daleth',
];

/// 把用户写的 TikZ 源码补成 TikZJax 能吃的完整 LaTeX 文档。
///
/// TikZJax 只接受完整文档（内部固定执行 `\input input.tex \end`），而笔记里写的
/// 往往是下面几种形态，需要逐一补齐：
///
/// 1. 裸图形命令（`\draw ...;`）——补 `tikzpicture` 与 document；
/// 2. 只有 `\begin{tikzpicture}` / `circuitikz` / `tikzcd` 环境——只补 document；
/// 3. 带 `\documentclass` 的完整文档——**剥掉文档外壳**（见 [_shellPackages]），
///    其余导言区原样保留，否则引擎报 `Two \documentclass`；
/// 4. 只写了 `\usepackage{...}` 而没写 document——把导言区抬到 document 之前。
///
/// 另外引擎只内置了部分宏包，`\text{k}`（amsmath）这类写法缺包时会报一句
/// `Undefined control sequence`，很难自查，所以这里按用到的宏自动补
/// `\usepackage{amsmath}` / `\usepackage{amssymb}`（用户自己写过的就不重复加）。
///
/// 判断依据只认字面标记（大小写不敏感），不做 LaTeX 语法分析。
String normalizeTikzSource(String source) {
  final text = source.trim();
  if (text.isEmpty) return text;

  // 先摘掉 document 结束标记，再按 `\begin{document}` 切成「导言区 / 正文」：
  // 写成一行（`\begin{document} ... \end{document}`）时按行切会误判。
  final withoutEnd = text.replaceAll(_documentEndPattern, '');
  final parts = withoutEnd.split(_documentBeginPattern);
  // 没有 `\begin{document}` 时整段都还没分流，先把开头连续的导言命令抬出去，
  // 剩下的才当成图形正文。
  final whole = parts.length == 1 || parts.skip(1).join('\n').trim().isEmpty;
  var preambleText = whole ? '' : parts.first;
  var bodyText = whole ? parts.first : parts.skip(1).join('\n');
  if (whole) {
    final lines = parts.first.split('\n');
    var split = 0;
    while (split < lines.length && _isPreambleLine(lines[split])) {
      split++;
    }
    preambleText = lines.take(split).join('\n');
    bodyText = lines.skip(split).join('\n');
  }

  final preamble = <String>[];
  for (final line in preambleText.split('\n')) {
    if (_documentClassPattern.hasMatch(line)) continue;
    final stripped = _stripShellPackages(line);
    if (stripped != null) {
      if (stripped.isNotEmpty) preamble.add(stripped);
      continue;
    }
    preamble.add(line);
  }
  // 抬出来的导言区可能带首尾空行，去掉但保留内部空行（导言区一般没有空行）。
  while (preamble.isNotEmpty && preamble.first.trim().isEmpty) {
    preamble.removeAt(0);
  }
  while (preamble.isNotEmpty && preamble.last.trim().isEmpty) {
    preamble.removeLast();
  }

  final preambleJoined = preamble.join('\n');
  final body = bodyText.trim();

  final autoPackages = <String>[
    if (!_loadsPackage(preambleJoined, 'amsmath') &&
        _usesAny(body, _amsmathMarkers))
      'amsmath',
    if (!_loadsPackage(preambleJoined, 'amssymb') &&
        _usesAny(body, _amssymbMarkers))
      'amssymb',
  ];

  final buffer = StringBuffer();
  for (final line in preamble) {
    buffer.writeln(line);
  }
  for (final name in autoPackages) {
    buffer.writeln('\\usepackage{$name}');
  }
  buffer.writeln(r'\begin{document}');
  final wrap = !_opensOwnPicture(body);
  if (wrap) buffer.writeln(r'\begin{tikzpicture}');
  if (body.isNotEmpty) buffer.writeln(body);
  if (wrap) buffer.writeln(r'\end{tikzpicture}');
  buffer.write(r'\end{document}');
  return buffer.toString();
}

final RegExp _documentBeginPattern = RegExp(
  r'\\begin\s*\{document\}',
  caseSensitive: false,
);

final RegExp _documentEndPattern = RegExp(
  r'\\end\s*\{document\}',
  caseSensitive: false,
);

bool _isPreambleLine(String line) {
  final trimmed = line.trim();
  if (trimmed.isEmpty) return true;
  if (trimmed.startsWith('%')) return true;
  return _preambleLinePattern.hasMatch(line);
}

/// 去掉 `\usepackage{...}` 里的外壳宏包；返回 null 表示这行不是 usepackage，
/// 返回空串表示整行都该删掉。
String? _stripShellPackages(String line) {
  final match = _usepackagePattern.firstMatch(line);
  if (match == null) return null;
  final options = match.group(1) ?? '';
  final names = match
      .group(2)!
      .split(',')
      .map((name) => name.trim())
      .where((name) => name.isNotEmpty)
      .toList();
  final kept = names
      .where((name) => !_shellPackages.contains(name.toLowerCase()))
      .toList();
  if (kept.length == names.length) return null;
  if (kept.isEmpty) return '';
  return '\\usepackage$options{${kept.join(',')}}';
}

/// `mathtools` 依赖 amsmath，写了它就不用再补。
bool _loadsPackage(String preamble, String name) {
  // 逐个 `\usepackage{...}` 拆包名，「xcolor,amsmath」这种逗号列表里的也要认出来，
  // 否则会重复 `\usepackage{amsmath}`（重复本身不报错，但没必要，日志也乱）。
  for (final match in _usepackagePattern.allMatches(preamble)) {
    final names = match.group(2)!.split(',').map((e) => e.trim().toLowerCase());
    for (final loaded in names) {
      if (loaded == name) return true;
      if (name == 'amsmath' && loaded == 'mathtools') return true;
    }
  }
  return false;
}

bool _usesAny(String body, List<String> markers) {
  for (final marker in markers) {
    if (body.contains(marker)) return true;
  }
  return false;
}

/// `tikzpicture` / `circuitikz` / `tikzcd` 自己就是画布，再包一层会变成嵌套画布。
bool _opensOwnPicture(String body) {
  final lower = body.toLowerCase();
  return lower.contains(r'\begin{tikzpicture}') ||
      lower.contains(r'\begin{circuitikz}') ||
      lower.contains(r'\begin{tikzcd}');
}

/// 图表编译 / 渲染失败。
class DiagramRenderException implements Exception {
  DiagramRenderException(this.message);

  final String message;

  @override
  String toString() => message;
}
