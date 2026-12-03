import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pie_note/ui/notes/note_pdf_export.dart';
import 'package:pie_note/ui/notes/pdf_export_dialog.dart';
import 'package:pie_note/ui/notes/pdf_export_strings.dart';

/// 打开表单并把结果写回 [captured]。
Future<void> _openDialog(
  WidgetTester tester, {
  required void Function(PdfExportOptions?) onResult,
  String noteName = '测试笔记',
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () async {
                final options = await showPdfExportDialog(
                  context,
                  noteName: noteName,
                );
                onResult(options);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('表单展示截图里的全部设置项与说明文案', (tester) async {
    await _openDialog(tester, onResult: (_) {});

    expect(find.text(PdfExportStrings.dialogTitle), findsOneWidget);
    expect(
      find.text(PdfExportStrings.dialogDescription('测试笔记')),
      findsOneWidget,
    );
    expect(find.text(PdfExportStrings.includeTitle), findsOneWidget);
    expect(find.text(PdfExportStrings.pageSize), findsOneWidget);
    expect(find.text(PdfExportStrings.landscape), findsOneWidget);
    expect(find.text(PdfExportStrings.margin), findsOneWidget);
    expect(find.text(PdfExportStrings.scale), findsOneWidget);
    // 默认值：A4 / 默认边距 / 100%。
    expect(find.text(PdfExportStrings.sizeA4), findsOneWidget);
    expect(find.text(PdfExportStrings.marginDefault), findsOneWidget);
    expect(find.text('100'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
    expect(find.byType(Switch), findsNWidgets(2));
  });

  testWidgets('点「取消」返回 null', (tester) async {
    PdfExportOptions? result;
    await _openDialog(tester, onResult: (value) => result = value);

    await tester.tap(find.text(PdfExportStrings.cancel));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });

  testWidgets('点「导出」返回默认设置', (tester) async {
    PdfExportOptions? result;
    await _openDialog(tester, onResult: (value) => result = value);

    await tester.tap(find.text(PdfExportStrings.export));
    await tester.pumpAndSettle();
    expect(result, const PdfExportOptions());
  });

  testWidgets('切换「将笔记名作为标题」与「横向打印」后随结果返回', (tester) async {
    PdfExportOptions? result;
    await _openDialog(tester, onResult: (value) => result = value);

    final switches = find.byType(Switch);
    await tester.tap(switches.at(0));
    await tester.pumpAndSettle();
    await tester.tap(switches.at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text(PdfExportStrings.export));
    await tester.pumpAndSettle();

    expect(result?.includeTitle, isTrue);
    expect(result?.landscape, isTrue);
  });

  testWidgets('页面尺寸与页边距可以通过下拉切换', (tester) async {
    PdfExportOptions? result;
    await _openDialog(tester, onResult: (value) => result = value);

    await tester.tap(find.text(PdfExportStrings.sizeA4));
    await tester.pumpAndSettle();
    await tester.tap(find.text(PdfExportStrings.sizeA5).last);
    await tester.pumpAndSettle();

    await tester.tap(find.text(PdfExportStrings.marginDefault));
    await tester.pumpAndSettle();
    await tester.tap(find.text(PdfExportStrings.marginNarrow).last);
    await tester.pumpAndSettle();

    await tester.tap(find.text(PdfExportStrings.export));
    await tester.pumpAndSettle();
    expect(result?.pageSize, PdfExportPageSize.a5);
    expect(result?.margin, PdfExportMargin.narrow);
  });

  testWidgets('缩放滑块改变数值:百分比文本同步更新', (tester) async {
    PdfExportOptions? result;
    await _openDialog(tester, onResult: (value) => result = value);

    final slider = find.byType(Slider);
    final rect = tester.getRect(slider);
    // 拖到最右端 → 200%（上限）。
    await tester.dragFrom(
      Offset(rect.center.dx, rect.center.dy),
      Offset(rect.width, 0),
    );
    await tester.pumpAndSettle();
    expect(find.text('200'), findsOneWidget);

    await tester.tap(find.text(PdfExportStrings.export));
    await tester.pumpAndSettle();
    expect(result?.scale, PdfExportOptions.maxScale);
  });
}
