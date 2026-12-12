import '../common/app_platform.dart';

/// 笔记编辑页文案。
class EditorStrings {
  const EditorStrings._();

  static const String newNote = '新建笔记';
  static const String editTitle = '编辑笔记';
  static const String titleHint = '标题';
  static const String contentHint = '开始书写 Markdown…';
  static const String save = '保存';

  /// 保存按钮的提示文案（快捷键随平台显示 Ctrl 或 ⌘）。
  static String get saveShortcut => '保存（${AppPlatform.shortcutKeyLabel}+S）';
  static const String saving = '保存中…';
  static const String savedToast = '笔记已保存';
  static const String saveFailed = '保存失败';
  static const String deleteTitle = '删除笔记';
  static const String deleteMessage = '确定删除当前笔记吗？删除后不可恢复。';
  static const String delete = '删除';
  static const String deletedToast = '笔记已删除';
  static const String unsavedTitle = '有未保存的修改';
  static const String unsavedMessage = '离开前是否保存当前修改？';
  static const String unsavedSaveAndLeave = '保存并离开';
  static const String unsavedDiscard = '不保存';
  static const String loadErrorTitle = '笔记加载失败';
  static const String untitled = '无标题笔记';
  static const String savedAt = '上次保存';
  static const String unsavedBadge = '未保存';

  /// 字数统计。
  static String charCount(int count) => '$count 字';
  static const String neverSaved = '尚未保存';
  static const String emptyPreview = '（内容为空，切回编辑模式开始书写）';

  // 视图模式（参考 Obsidian：实时预览 / 源码 / 阅读）
  static const String modeLive = '实时预览';
  static const String modeSource = '源码';
  static const String modeReading = '阅读';
  static const String switchMode = '视图模式';
  static const String startWriting = '开始书写';
  static const String paneSource = 'MARKDOWN 源码';
  static const String taskDone = '已完成';
  static const String taskTodo = '未完成';

  // 大纲
  static const String outline = '大纲';
  static const String outlineTooltip = '大纲：按标题跳转';
  static const String outlineHide = '隐藏大纲';
  static const String outlineEmptyTitle = '这篇笔记还没有标题';
  static const String outlineEmptyMessage = '用「# 标题」写下小标题后，这里会生成可跳转的大纲。';
  static const String outlineUntitledHeading = '（空标题）';
  static const String outlineCollapseAll = '全部折叠';
  static const String outlineExpandAll = '全部展开';
  static const String outlineCollapseOne = '折叠此标题';
  static const String outlineExpandOne = '展开此标题';

  /// 大纲侧栏左侧分隔条的提示：可左右拖动调宽，双击恢复默认。
  static const String outlineResizeTooltip = '拖动调整大纲宽度，双击恢复默认';

  static String outlineCount(int count) => '$count 个标题';

  /// 目录里的锚点找不到对应标题（可能标题被改名 / 删掉了）。
  static String anchorNotFound(String fragment) => '没找到锚点「$fragment」对应的标题';

  // Mermaid 图表（```mermaid 代码块）
  static const String mermaidOpenViewer = '查看大图';
  static const String mermaidEditSource = '编辑源码';
  static const String mermaidCloseViewer = '关闭';

  /// Mermaid 渲染失败时的提示：保留源码并说明原因，绝不静默丢内容。
  static String mermaidRenderFailed(String reason) => '图表渲染失败，已显示源码：$reason';

  // LaTeX 公式（`$...$` / `$$...$$` / ```math）
  /// 公式解析失败时的提示：保留源码并说明原因，绝不静默丢内容。
  static String mathRenderFailed(String reason) => '公式渲染失败，已显示源码：$reason';

  // TikZ / WaveDrom（后台无头 WebView / Linux worker 编译）
  static const String diagramRendering = '正在渲染…';
  static const String diagramFirstTikz = '首次渲染 TikZ 需要加载 TeX 引擎，可能需要十几秒…';
  static const String diagramOpenViewer = '查看大图';
  static const String diagramEditSource = '编辑源码';
  static const String diagramCloseViewer = '关闭';
  static const String diagramRetry = '重试';

  /// 本平台根本没有图表宿主（iOS / macOS / Web）。
  static const String diagramUnsupportedPlatform =
      '当前平台暂不支持该图表渲染（需要 Android / Windows / Linux 桌面端），已显示源码。';

  /// Linux：安装包里没有带 worker（构建机缺 WebKitGTK 开发包）。
  static const String diagramMissingWorker =
      '安装包里缺少图表编译组件，已显示源码。请使用官方 Linux 安装包，'
      '或用 libwebkit2gtk-4.1-dev 重新构建。';

  /// Linux：没有图形会话（纯 SSH 终端 / 无头服务器）。
  static const String diagramMissingDisplay =
      '当前没有图形会话（DISPLAY / WAYLAND_DISPLAY 为空），图表无法渲染，已显示源码。';

  /// 图表编译失败：保留源码并说明原因。
  static String diagramRenderFailed(String reason) => '图表渲染失败，已显示源码：$reason';

  // Markdown 工具条
  static const String toolH1 = '一级标题';
  static const String toolH2 = '二级标题';
  static const String toolBold = '加粗';
  static const String toolItalic = '斜体';
  static const String toolStrike = '删除线';
  static const String toolCode = '行内代码';
  static const String toolCodeBlock = '代码块';
  static const String toolBullet = '无序列表';
  static const String toolNumbered = '有序列表';
  static const String toolQuote = '引用';
  static const String toolCheckbox = '待办事项';
  static const String toolLink = '链接';
  static const String toolWiki = '双链笔记';

  // 查找与替换
  static const String findHint = '查找';
  static const String replaceHint = '替换为';
  static const String findNoResult = '无结果';
  static const String findPrevious = '上一个';
  static const String findNext = '下一个';
  static const String findMatchCase = '区分大小写';
  static const String findReplaceOne = '替换';
  static const String findReplaceAll = '全部替换';
  static const String findClose = '关闭查找';
  static const String findIncludeCodeBlocks = '代码块内也替换';
  static const String findCodeBlockSkipped = '该匹配位于代码块内，已跳过；可在查找栏打开「代码块内也替换」。';
  static const String findNoReplaceMatch = '没有可替换的匹配';

  /// 查找入口的提示（快捷键随平台显示 Ctrl 或 ⌘）。
  static String get findReplaceTooltip =>
      '查找与替换（${AppPlatform.shortcutKeyLabel}+F）';

  static String findMatchCount(int current, int total) => '$current / $total';

  /// 代码块里还有匹配时的作用域提示：让用户明确「默认不替换代码块」。
  static String findCodeBlockNotice(int count) => '有 $count 处匹配位于代码块内，默认不替换。';

  /// 用户已打开「代码块内也替换」时的提示。
  static String findCodeBlockIncluded(int count) => '代码块内 $count 处将一并替换。';

  static String findReplaced(int count) => '已替换 $count 处';

  static String findReplacedSkipping(int replaced, int skipped) =>
      '已替换 $replaced 处，跳过代码块内 $skipped 处';

  /// 正文里没有匹配、只有代码块里有时，明确告诉用户为什么没替换。
  static String findReplaceSkippedOnly(int skipped) =>
      '代码块内 $skipped 处未替换；可打开「代码块内也替换」。';
}
