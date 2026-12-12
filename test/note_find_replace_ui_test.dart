import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pie_note/data/api_client.dart';
import 'package:pie_note/state/providers.dart';
import 'package:pie_note/ui/notes/editor_strings.dart';
import 'package:pie_note/ui/notes/note_editor_screen.dart';
import 'package:pie_note/ui/notes/note_find_replace_bar.dart';

const Map<String, String> _jsonHeaders = {
  'content-type': 'application/json; charset=utf-8',
};

http.Response _json(Object? body) =>
    http.Response(jsonEncode(body), 200, headers: _jsonHeaders);

/// 正文、围栏代码块、尾部各有一处 `hello`。
const String _noteContent =
    '# 标题\n\n正文 hello 世界\n\n'
    '```dart\nhello();\n```\n\n尾部 hello\n';

ApiClient _fakeClient() {
  return ApiClient(
    baseUrl: 'http://127.0.0.1:5055',
    password: 'pw',
    httpClient: MockClient((request) async {
      return _json({
        'id': 'note:demo',
        'title': '查找替换演示',
        'content': _noteContent,
        'note_type': 'human',
        'updated': '2026-12-12 03:00:00+00:00',
      });
    }),
  );
}

Future<void> _pumpEditor(WidgetTester tester, Size size) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);

  final client = _fakeClient();
  addTearDown(client.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [apiClientProvider.overrideWithValue(client)],
      child: const MaterialApp(home: NoteEditorScreen(noteId: 'note:demo')),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openFind(WidgetTester tester) async {
  await tester.tap(find.byTooltip(EditorStrings.findReplaceTooltip));
  await tester.pumpAndSettle();
  expect(find.byType(NoteFindReplaceBar), findsOneWidget);
}

/// 源码输入框里的正文：四个输入框里唯一含换行的那个。
String _sourceText(WidgetTester tester) {
  return _sourceController(tester).text;
}

/// 源码输入框的控制器（四个输入框里唯一含换行的那个）。
TextEditingController _sourceController(WidgetTester tester) {
  for (final field in tester.widgetList<TextField>(find.byType(TextField))) {
    final controller = field.controller;
    if (controller != null && controller.text.contains('\n')) return controller;
  }
  throw StateError('没有找到源码输入框');
}

Future<void> _enterQuery(WidgetTester tester, String query) async {
  await tester.enterText(find.byKey(NoteFindReplaceBar.queryFieldKey), query);
  await tester.pumpAndSettle();
}

Future<void> _enterReplacement(WidgetTester tester, String value) async {
  await tester.enterText(
    find.byKey(NoteFindReplaceBar.replacementFieldKey),
    value,
  );
  await tester.pumpAndSettle();
}

Future<void> _switchTo(WidgetTester tester, String modeLabel) async {
  await tester.tap(find.byTooltip(EditorStrings.switchMode));
  await tester.pumpAndSettle();
  await tester.tap(find.text(modeLabel).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('打开查找栏会切到源码视图，并统计正文 / 代码块内的匹配', (tester) async {
    await _pumpEditor(tester, const Size(1100, 820));
    await _switchTo(tester, EditorStrings.modeReading);
    expect(find.text(EditorStrings.paneSource), findsOneWidget);

    await _openFind(tester);

    // 阅读视图的源码对照栏消失 = 已经切到源码视图。
    expect(find.text(EditorStrings.paneSource), findsNothing);
    await _enterQuery(tester, 'hello');

    expect(find.text(EditorStrings.findMatchCount(1, 3)), findsOneWidget);
    expect(find.text(EditorStrings.findCodeBlockNotice(1)), findsOneWidget);
    expect(
      find.byKey(NoteFindReplaceBar.includeCodeBlocksSwitchKey),
      findsOneWidget,
    );
  });

  testWidgets('全部替换默认跳过代码块，并提示跳过数', (tester) async {
    await _pumpEditor(tester, const Size(1100, 820));
    await _openFind(tester);
    await _enterQuery(tester, 'hello');
    await _enterReplacement(tester, 'hi');

    await tester.tap(find.byKey(NoteFindReplaceBar.replaceAllButtonKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text(EditorStrings.findReplacedSkipping(2, 1)), findsOneWidget);
    final text = _sourceText(tester);
    expect(text, contains('正文 hi 世界'));
    expect(text, contains('尾部 hi'));
    // 代码块原样保留。
    expect(text, contains('```dart\nhello();\n```'));
    // 替换会标脏（保存按钮上的 Badge 与状态行）。
    expect(find.text(EditorStrings.unsavedBadge), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('打开「代码块内也替换」后全部替换会改代码块', (tester) async {
    await _pumpEditor(tester, const Size(1100, 820));
    await _openFind(tester);
    await _enterQuery(tester, 'hello');
    await _enterReplacement(tester, 'hi');

    await tester.tap(find.byKey(NoteFindReplaceBar.includeCodeBlocksSwitchKey));
    await tester.pumpAndSettle();
    expect(find.text(EditorStrings.findCodeBlockIncluded(1)), findsOneWidget);

    await tester.tap(find.byKey(NoteFindReplaceBar.replaceAllButtonKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text(EditorStrings.findReplaced(3)), findsOneWidget);
    final text = _sourceText(tester);
    expect(text, contains('```dart\nhi();\n```'));
    expect(text, isNot(contains('hello')));

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('单处替换代码块内匹配时先跳过，用户打开开关后才替换', (tester) async {
    await _pumpEditor(tester, const Size(1100, 820));
    await _openFind(tester);
    await _enterQuery(tester, 'hello');
    await _enterReplacement(tester, 'hi');

    // 第 1 处正文 → 第 2 处代码块。
    await tester.tap(find.byTooltip(EditorStrings.findNext));
    await tester.pump();

    await tester.tap(find.byKey(NoteFindReplaceBar.replaceButtonKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text(EditorStrings.findCodeBlockSkipped), findsOneWidget);
    expect(_sourceText(tester), contains('hello();'));

    await tester.pump(const Duration(seconds: 4));

    await tester.tap(find.byKey(NoteFindReplaceBar.includeCodeBlocksSwitchKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(NoteFindReplaceBar.replaceButtonKey));
    await tester.pumpAndSettle();

    expect(_sourceText(tester), contains('hi();'));
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('窄窗口查找栏不溢出，代码块开关提示可换行', (tester) async {
    await _pumpEditor(tester, const Size(360, 780));
    await _openFind(tester);
    await _enterQuery(tester, 'hello');
    expect(tester.takeException(), isNull);
    expect(find.byKey(NoteFindReplaceBar.replaceAllButtonKey), findsOneWidget);
  });

  testWidgets('源码里所有匹配都铺底色，关闭查找后清除', (tester) async {
    await _pumpEditor(tester, const Size(1100, 820));
    await _openFind(tester);
    await _enterQuery(tester, 'hello');

    var context = tester.element(find.byType(NoteFindReplaceBar));
    var highlighted = 0;
    _sourceController(tester)
        .buildTextSpan(
          context: context,
          style: const TextStyle(),
          withComposing: false,
        )
        .visitChildren((child) {
          if (child.style?.backgroundColor != null) highlighted++;
          return true;
        });
    expect(highlighted, 3);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    highlighted = 0;
    _sourceController(tester)
        .buildTextSpan(
          context: tester.element(find.byType(TextField).last),
          style: const TextStyle(),
          withComposing: false,
        )
        .visitChildren((child) {
          if (child.style?.backgroundColor != null) highlighted++;
          return true;
        });
    expect(highlighted, 0);
  });

  testWidgets('Esc 关闭查找栏，正文与未保存状态保持不变', (tester) async {
    await _pumpEditor(tester, const Size(1000, 800));
    await _openFind(tester);
    await _enterQuery(tester, 'hello');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.byType(NoteFindReplaceBar), findsNothing);
    expect(_sourceText(tester), _noteContent);
  });

  testWidgets('Ctrl+F 打开查找栏并聚焦查找框', (tester) async {
    await _pumpEditor(tester, const Size(1000, 800));
    await _switchTo(tester, EditorStrings.modeSource);
    await tester.tap(find.byType(TextField).last);
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(find.byType(NoteFindReplaceBar), findsOneWidget);
    final query = tester.widget<TextField>(
      find.byKey(NoteFindReplaceBar.queryFieldKey),
    );
    expect(query.focusNode?.hasFocus, isTrue);
  });

  testWidgets('查询串来自当前选区（只带单行）', (tester) async {
    await _pumpEditor(tester, const Size(1000, 800));
    await _switchTo(tester, EditorStrings.modeSource);

    // 在源码里选中「正文」两个词之外的 hello。
    final contentField = find.byType(TextField).last;
    await tester.tap(contentField);
    await tester.pumpAndSettle();
    final controller = tester.widget<TextField>(contentField).controller!;
    final start = controller.text.indexOf('hello');
    controller.selection = TextSelection(
      baseOffset: start,
      extentOffset: start + 'hello'.length,
    );
    await tester.pump();

    await _openFind(tester);
    expect(
      tester
          .widget<TextField>(find.byKey(NoteFindReplaceBar.queryFieldKey))
          .controller
          ?.text,
      'hello',
    );
    expect(find.text(EditorStrings.findMatchCount(1, 3)), findsOneWidget);
  });
}
