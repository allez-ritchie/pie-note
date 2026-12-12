import 'package:flutter/material.dart';

import 'editor_strings.dart';

/// 笔记正文的查找与替换栏。
///
/// 只管展示与收集输入，匹配、光标跳转与正文改写都由
/// `note_editor_screen.dart` 持有（它才拿得到整篇正文的控制器）。
///
/// 代码块作用域是**显式选择**：默认不替换围栏代码块里的文本；当正文里确实
/// 存在代码块内匹配时，第三行会说明有多少处，并给出「代码块内也替换」开关。
/// 没有代码块内匹配时不显示这一行，避免无关选项干扰。
class NoteFindReplaceBar extends StatelessWidget {
  const NoteFindReplaceBar({
    super.key,
    required this.queryController,
    required this.replacementController,
    required this.queryFocusNode,
    required this.replacementFocusNode,
    required this.matchCount,
    required this.currentIndex,
    required this.codeMatchCount,
    required this.caseSensitive,
    required this.includeCodeBlocks,
    required this.onPrevious,
    required this.onNext,
    required this.onReplace,
    required this.onReplaceAll,
    required this.onToggleCaseSensitive,
    required this.onIncludeCodeBlocksChanged,
    required this.onClose,
  });

  static const Key queryFieldKey = ValueKey<String>('note-find-query');
  static const Key replacementFieldKey = ValueKey<String>('note-find-replace');
  static const Key replaceButtonKey = ValueKey<String>('note-find-replace-one');
  static const Key replaceAllButtonKey = ValueKey<String>(
    'note-find-replace-all',
  );
  static const Key includeCodeBlocksSwitchKey = ValueKey<String>(
    'note-find-include-code-blocks',
  );

  final TextEditingController queryController;
  final TextEditingController replacementController;
  final FocusNode queryFocusNode;
  final FocusNode replacementFocusNode;

  /// 全部匹配数（含代码块）。
  final int matchCount;

  /// 当前高亮匹配的下标；-1 表示还没有定位到某一处。
  final int currentIndex;

  /// 其中位于围栏代码块里的匹配数。
  final int codeMatchCount;

  final bool caseSensitive;
  final bool includeCodeBlocks;

  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onReplace;
  final VoidCallback onReplaceAll;
  final VoidCallback onToggleCaseSensitive;
  final ValueChanged<bool> onIncludeCodeBlocksChanged;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final counter = matchCount == 0
        ? EditorStrings.findNoResult
        : EditorStrings.findMatchCount(
            currentIndex < 0 ? 1 : currentIndex + 1,
            matchCount,
          );
    return Material(
      color: scheme.surfaceContainerLow,
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.6),
            ),
          ),
        ),
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.search_rounded,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _FindField(
                    fieldKey: queryFieldKey,
                    controller: queryController,
                    focusNode: queryFocusNode,
                    hintText: EditorStrings.findHint,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => onNext(),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  counter,
                  style: textTheme.labelMedium?.copyWith(
                    color: matchCount == 0
                        ? scheme.error
                        : scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                _BarIconButton(
                  tooltip: EditorStrings.findPrevious,
                  icon: Icons.keyboard_arrow_up_rounded,
                  onPressed: matchCount == 0 ? null : onPrevious,
                ),
                _BarIconButton(
                  tooltip: EditorStrings.findNext,
                  icon: Icons.keyboard_arrow_down_rounded,
                  onPressed: matchCount == 0 ? null : onNext,
                ),
                _CaseSensitiveButton(
                  selected: caseSensitive,
                  onPressed: onToggleCaseSensitive,
                ),
                _BarIconButton(
                  tooltip: EditorStrings.findClose,
                  icon: Icons.close_rounded,
                  onPressed: onClose,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(
                  Icons.find_replace_rounded,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _FindField(
                    fieldKey: replacementFieldKey,
                    controller: replacementController,
                    focusNode: replacementFocusNode,
                    hintText: EditorStrings.replaceHint,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => onReplace(),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  key: replaceButtonKey,
                  style: _compactButtonStyle,
                  onPressed: matchCount == 0 ? null : onReplace,
                  child: const Text(EditorStrings.findReplaceOne),
                ),
                TextButton(
                  key: replaceAllButtonKey,
                  style: _compactButtonStyle,
                  onPressed: matchCount == 0 ? null : onReplaceAll,
                  child: const Text(EditorStrings.findReplaceAll),
                ),
              ],
            ),
            if (codeMatchCount > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  children: [
                    Icon(Icons.code_rounded, size: 16, color: scheme.tertiary),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        includeCodeBlocks
                            ? EditorStrings.findCodeBlockIncluded(
                                codeMatchCount,
                              )
                            : EditorStrings.findCodeBlockNotice(codeMatchCount),
                        style: textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.3,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      EditorStrings.findIncludeCodeBlocks,
                      style: textTheme.labelSmall?.copyWith(
                        color: includeCodeBlocks
                            ? scheme.tertiary
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                    SizedBox(
                      height: 32,
                      child: Switch.adaptive(
                        key: includeCodeBlocksSwitchKey,
                        value: includeCodeBlocks,
                        onChanged: onIncludeCodeBlocksChanged,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  static final ButtonStyle _compactButtonStyle = TextButton.styleFrom(
    minimumSize: const Size(0, 32),
    padding: const EdgeInsets.symmetric(horizontal: 8),
    visualDensity: VisualDensity.compact,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );
}

/// 无边框但带浅底色的紧凑输入框（查找 / 替换两个输入框共用）。
class _FindField extends StatelessWidget {
  const _FindField({
    required this.fieldKey,
    required this.controller,
    required this.focusNode,
    required this.hintText,
    required this.textInputAction,
    required this.onSubmitted,
  });

  /// 挂在真正的 [TextField] 上：测试与 `enterText` 都需要直接命中输入框。
  final Key fieldKey;

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hintText;
  final TextInputAction textInputAction;
  final ValueChanged<String> onSubmitted;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return TextField(
      key: fieldKey,
      controller: controller,
      focusNode: focusNode,
      textInputAction: textInputAction,
      onSubmitted: onSubmitted,
      maxLines: 1,
      style: Theme.of(context).textTheme.bodyMedium,
      decoration: InputDecoration(
        hintText: hintText,
        isDense: true,
        filled: true,
        fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: scheme.primary, width: 1.2),
        ),
      ),
    );
  }
}

/// 区分大小写开关：`Aa` 高亮表示开启（与浏览器 / 编辑器的常见写法一致）。
class _CaseSensitiveButton extends StatelessWidget {
  const _CaseSensitiveButton({required this.selected, required this.onPressed});

  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: EditorStrings.findMatchCase,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? scheme.primaryContainer : null,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            'Aa',
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: selected
                  ? scheme.onPrimaryContainer
                  : scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _BarIconButton extends StatelessWidget {
  const _BarIconButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon),
      iconSize: 20,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints.tightFor(width: 32, height: 32),
      padding: EdgeInsets.zero,
    );
  }
}
