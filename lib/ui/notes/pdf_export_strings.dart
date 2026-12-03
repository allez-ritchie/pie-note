import '../common/strings.dart';

/// 「导出为 PDF」设置表单与导出结果的全部文案。
///
/// 与 `editor_strings.dart` 分开，避免编辑器文案文件继续膨胀；两者都属于笔记模块，
/// 共享的通用文案仍在 `lib/ui/common/strings.dart`（`S`）。
class PdfExportStrings {
  const PdfExportStrings._();

  // 菜单项 / 表单
  static const String menuItem = '导出为 PDF';
  static const String dialogTitle = '导出为 PDF';
  static String dialogDescription(String noteName) =>
      '使用以下设置将 “$noteName” 导出为 PDF。';
  static const String includeTitle = '将笔记名作为标题';
  static const String pageSize = '页面尺寸';
  static const String landscape = '横向打印';
  static const String margin = '页边距';
  static const String scale = '缩放百分比';
  static const String export = '导出';
  static const String cancel = S.cancel;

  /// 笔记还没保存过（没有标题）时，表单说明与文件名用这个占位。
  static const String untitled = '未命名笔记';

  // 页面尺寸（Obsidian 用的就是这几档，保持英文缩写不翻译）
  static const String sizeA3 = 'A3';
  static const String sizeA4 = 'A4';
  static const String sizeA5 = 'A5';
  static const String sizeLetter = 'Letter';
  static const String sizeLegal = 'Legal';
  static const String sizeTabloid = 'Tabloid';

  // 页边距档位
  static const String marginDefault = '默认';
  static const String marginNone = '无';
  static const String marginNarrow = '窄';
  static const String marginMedium = '适中';
  static const String marginWide = '宽';

  // 导出过程 / 结果
  static const String generating = '正在生成 PDF…';
  /// 图表块（mermaid / 公式 / tikz / wavedrom）渲染失败时的说明行。
  static String figureFallback(String reason) => '图表渲染失败，已导出源码：$reason';
  static const String saveDialogTitle = '保存 PDF';
  static String savedToast(String path) => 'PDF 已导出：$path';
  static const String sharedToast = 'PDF 已生成，请在分享面板选择保存位置';
  static const String failedToast = '导出 PDF 失败';
  static const String emptyNoteToast = '笔记内容为空，没有可导出的内容';
}
