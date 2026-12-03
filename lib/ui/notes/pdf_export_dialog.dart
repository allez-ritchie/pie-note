import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../common/strings.dart';
import 'note_pdf_export.dart';
import 'pdf_export_strings.dart';

/// 打开「导出为 PDF」设置表单（对应 Obsidian 的导出弹窗）。
///
/// 返回用户确认后的 [PdfExportOptions]；用户取消时返回 null。
Future<PdfExportOptions?> showPdfExportDialog(
  BuildContext context, {
  required String noteName,
  PdfExportOptions initial = const PdfExportOptions(),
}) {
  return showDialog<PdfExportOptions>(
    context: context,
    builder: (_) => _PdfExportDialog(noteName: noteName, initial: initial),
  );
}

class _PdfExportDialog extends StatefulWidget {
  const _PdfExportDialog({required this.noteName, required this.initial});

  final String noteName;
  final PdfExportOptions initial;

  @override
  State<_PdfExportDialog> createState() => _PdfExportDialogState();
}

class _PdfExportDialogState extends State<_PdfExportDialog> {
  late PdfExportOptions _options = widget.initial;

  void _update(PdfExportOptions options) {
    if (options == _options) return;
    setState(() => _options = options);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = widget.noteName.trim();
    return AlertDialog(
      title: Row(
        children: [
          const Expanded(child: Text(PdfExportStrings.dialogTitle)),
          // 对齐截图右上角的关闭按钮。
          IconButton(
            tooltip: S.cancel,
            visualDensity: VisualDensity.compact,
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded, size: 20),
          ),
        ],
      ),
      contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
      content: SizedBox(
        // 窄屏（手机竖屏）上夹到可用宽度，避免固定 420 撑破弹窗。
        width: math.min(
          420,
          MediaQuery.sizeOf(context).width - 96,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                PdfExportStrings.dialogDescription(
                  name.isEmpty ? PdfExportStrings.untitled : name,
                ),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              const Divider(height: 1),
              _SettingRow(
                label: PdfExportStrings.includeTitle,
                child: Switch.adaptive(
                  value: _options.includeTitle,
                  onChanged: (value) =>
                      _update(_options.copyWith(includeTitle: value)),
                ),
              ),
              const Divider(height: 1),
              _SettingRow(
                label: PdfExportStrings.pageSize,
                child: _BorderedDropdown<PdfExportPageSize>(
                  value: _options.pageSize,
                  items: PdfExportPageSize.values,
                  labelOf: (value) => value.label,
                  onChanged: (value) =>
                      _update(_options.copyWith(pageSize: value)),
                ),
              ),
              const Divider(height: 1),
              _SettingRow(
                label: PdfExportStrings.landscape,
                child: Switch.adaptive(
                  value: _options.landscape,
                  onChanged: (value) =>
                      _update(_options.copyWith(landscape: value)),
                ),
              ),
              const Divider(height: 1),
              _SettingRow(
                label: PdfExportStrings.margin,
                child: _BorderedDropdown<PdfExportMargin>(
                  value: _options.margin,
                  items: PdfExportMargin.values,
                  labelOf: (value) => value.label,
                  onChanged: (value) =>
                      _update(_options.copyWith(margin: value)),
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Expanded(child: Text(PdfExportStrings.scale)),
                    SizedBox(
                      width: 44,
                      child: Text(
                        '${_options.scale}',
                        maxLines: 1,
                        softWrap: false,
                        textAlign: TextAlign.right,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 160,
                      child: Slider(
                        value: _options.scale.toDouble(),
                        min: PdfExportOptions.minScale.toDouble(),
                        max: PdfExportOptions.maxScale.toDouble(),
                        divisions: (PdfExportOptions.maxScale -
                                PdfExportOptions.minScale) ~/
                            PdfExportOptions.scaleStep,
                        label: '${_options.scale}%',
                        onChanged: (value) => _update(
                          _options.copyWith(
                            scale: (value / PdfExportOptions.scaleStep)
                                    .round() *
                                PdfExportOptions.scaleStep,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
            ],
          ),
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
      actions: [
        // 截图里「导出」在左、「取消」在右，与常见确认弹窗相反。
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_options),
          child: const Text(PdfExportStrings.export),
        ),
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(PdfExportStrings.cancel),
        ),
      ],
    );
  }
}

/// 「左侧标题 + 右侧控件」的一行设置项。
class _SettingRow extends StatelessWidget {
  const _SettingRow({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          child,
        ],
      ),
    );
  }
}

/// 带边框的下拉框：视觉上对齐截图里那种「胶囊型」下拉。
class _BorderedDropdown<T> extends StatelessWidget {
  const _BorderedDropdown({
    required this.value,
    required this.items,
    required this.labelOf,
    required this.onChanged,
  });

  final T value;
  final List<T> items;
  final String Function(T value) labelOf;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isDense: true,
          borderRadius: BorderRadius.circular(8),
          style: theme.textTheme.bodyMedium,
          items: [
            for (final item in items)
              DropdownMenuItem<T>(value: item, child: Text(labelOf(item))),
          ],
          onChanged: (selected) {
            if (selected != null) onChanged(selected);
          },
        ),
      ),
    );
  }
}
