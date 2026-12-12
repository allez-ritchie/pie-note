import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/api_models.dart';
import '../../state/note_actions.dart';
import '../../state/providers.dart';
import '../../state/workspace.dart';
import '../common/formatters.dart';
import '../common/layout.dart';
import '../common/resizable_divider.dart';
import '../common/strings.dart';
import '../common/widgets.dart';
import '../home/workspace_strings.dart';
import '../notebooks/move_to_notebook_dialog.dart';
import '../notebooks/notes_strings.dart';
import 'editor_scroll_tail.dart';
import 'editor_strings.dart';
import 'live_preview_editor.dart';
import 'markdown_outline.dart';
import 'markdown_tasks.dart';
import 'markdown_toolbar.dart';
import 'markdown_view.dart';
import 'note_find_replace.dart';
import 'note_find_replace_bar.dart';
import 'note_pdf_export.dart';
import 'notes_outline_panel.dart';
import 'pdf_export_dialog.dart';
import 'pdf_export_strings.dart';

enum _LeaveAction { save, discard, cancel }

/// 笔记编辑页的大纲侧栏宽度约束（桌面端可拖拽调宽）。
class OutlineLayout {
  const OutlineLayout._();

  /// 未拖动过时的默认宽度（与旧版固定宽度一致）。
  static const double defaultWidth = 268;

  /// 侧栏最小宽度：再窄标题行会被图标按钮与 H 级别标签挤爆。
  static const double minWidth = 200;

  /// 侧栏最大宽度：再宽就喧宾夺主。
  static const double maxWidth = 520;

  /// 正文区至少要留出的宽度：决定侧栏能拖到多宽。
  static const double contentMinWidth = 480;

  /// 大纲侧栏打开时正文区的限宽（也是侧栏可用宽度的上限依据）。
  static const double maxFrameWidth = 1400;
}

/// 编辑器视图模式，对应 Obsidian「视图 + 模式」的简化：
/// - [live] 实时预览：渲染态直接编辑，点按段落就在该段位置显示源码（Live Preview）；
/// - [source] 源码模式：整篇 Markdown 纯文本编辑；
/// - [reading] 阅读视图：只渲染不可编辑，任务复选框仍可勾选。
enum EditorViewMode { live, source, reading }

/// 编辑页⋯菜单项（置顶 / 移至笔记本 / 创建副本 / 导出 PDF / 删除）。
enum _EditorAction { pin, move, duplicate, exportPdf, delete }

/// 笔记编辑器：编辑 / 预览双模式，新建与编辑共用。
///
/// 两种使用方式：
/// - **标签页**（默认）：由工作区外壳以 `tabId` + [WorkspaceTabBinding] 嵌入，
///   标题、未保存标记与摘要同步到标签条，关闭前的未保存确认由工作区统一处理；
/// - **独立路由**：不传 [WorkspaceTabBinding] 时保持旧行为，用 `Navigator.pop`
///   返回「内容是否有变更」。
class NoteEditorScreen extends ConsumerStatefulWidget {
  const NoteEditorScreen({
    super.key,
    this.noteId,
    this.notebookId,
    this.initialTitle,
    this.initialContent,
    this.tabId,
    this.binding,
  });

  /// 为空表示新建笔记。
  final String? noteId;

  /// 新建笔记归属的笔记本。
  final String? notebookId;

  final String? initialTitle;
  final String? initialContent;

  /// 所在标签页 id；独立路由时为 null。
  final String? tabId;

  /// 与工作区标签页的双向绑定；为 null 表示独立路由。
  final WorkspaceTabBinding? binding;

  bool get embedded => binding != null;

  @override
  ConsumerState<NoteEditorScreen> createState() => _NoteEditorScreenState();
}

class _NoteEditorScreenState extends ConsumerState<NoteEditorScreen>
    implements WorkspaceTabSession {
  late final TextEditingController _titleController;
  late final _FindHighlightController _contentController;
  final FocusNode _contentFocus = FocusNode();

  // ---------------------------------------------------------------------------
  // 查找与替换
  // ---------------------------------------------------------------------------

  /// 查找栏是否展开。展开时强制切到源码视图，匹配才能在源码里铺底色。
  bool _findOpen = false;

  final TextEditingController _findQueryController = TextEditingController();
  final TextEditingController _findReplaceController = TextEditingController();
  final FocusNode _findQueryFocus = FocusNode();
  final FocusNode _findReplaceFocus = FocusNode();

  /// 当前正文的全部匹配（含代码块内）。
  List<NoteTextMatch> _findMatches = const <NoteTextMatch>[];

  /// 当前定位到的匹配下标；-1 表示还没定位（替换时取光标附近那处）。
  int _findIndex = -1;

  bool _findCaseSensitive = false;

  /// 替换是否包含围栏代码块；默认 false，由用户在查找栏里显式打开。
  bool _findIncludeCodeBlocks = false;

  /// [_findMatches] 对应的正文，避免选区变化时也重算匹配。
  String _findMatchesText = '';

  String? _noteId;

  /// 笔记类型（human / ai），新建副本时保留。
  String _noteType = 'human';

  /// 当前归属笔记本（移动后会被改写；`widget.notebookId` 只用于首次构建）。
  String? _notebookId;
  String _baselineTitle = '';
  String _baselineContent = '';
  bool _dirty = false;
  bool _saving = false;

  /// 「置顶 / 移动 / 复制」这类菜单操作进行中：禁用菜单，但不影响 [_save]
  /// （它们需要先落盘，若复用 [_saving] 会让 [_save] 直接返回 false）。
  bool _actionBusy = false;
  bool _loadingRemote = false;
  EditorViewMode _viewMode = EditorViewMode.live;
  bool _changed = false;
  bool _allowPop = false;
  String? _loadError;
  DateTime? _lastSavedAt;

  /// 顶部轻提示（保存成功 / 轻量操作反馈）：小尺寸、半透明、不拦截点击。
  /// 放在顶部而不是底部，避免遮住正在编辑的正文（底部 SnackBar 会盖住输入区）。
  String? _toastText;
  bool _toastIsError = false;
  int _toastSeq = 0;
  Timer? _toastTimer;

  @override
  void initState() {
    super.initState();
    _noteId = widget.noteId;
    _notebookId = widget.notebookId;
    _titleController = TextEditingController(text: widget.initialTitle ?? '');
    _contentController = _FindHighlightController(
      text: widget.initialContent ?? '',
    );
    _baselineTitle = _titleController.text;
    _baselineContent = _contentController.text;
    _titleController.addListener(_recomputeDirty);
    _contentController.addListener(_recomputeDirty);
    _contentController.addListener(_handleCursorMoved);
    _contentController.addListener(_handleFindSourceChanged);
    _titleController.addListener(_publishTitle);
    _findQueryController.addListener(_handleFindQueryChanged);
    // 标签页绑定会写 Riverpod 状态，不能在 initState（构建期）同步做，
    // 否则会命中「Tried to modify a provider while the widget tree was building」。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.binding?.onSessionChanged?.call(this);
      _publishTitle();
    });
    if (_noteId != null) {
      _loadRemoteNote();
    }
  }

  @override
  bool get isDirty => _dirty;

  /// 工作区关闭标签页前调用；保存失败时页面自行提示并返回 false。
  @override
  Future<bool> save() => _save();

  /// 关闭标签页 / 删除笔记时丢弃草稿（页面随后被销毁）。
  @override
  void discardChanges() {
    _titleController.text = _baselineTitle;
    _contentController.text = _baselineContent;
    _dirty = false;
  }

  /// 标签条标题：标题输入框优先，为空时用正文首行兜底。
  ///
  /// 两者都为空（新建草稿刚打开）时不改标题，保留「新建笔记」这样的初始文案。
  void _publishTitle() {
    final title = _titleController.text.trim();
    final fallback = _contentController.text
        .split('\n')
        .map((line) => line.trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => '');
    if (title.isEmpty && fallback.isEmpty) return;
    widget.binding?.onTitleChanged?.call(title.isEmpty ? fallback : title);
  }

  @override
  void dispose() {
    // 会话注销由工作区在 closeTab 时完成：dispose 阶段不能改 provider 状态。
    _toastTimer?.cancel();
    _titleController.dispose();
    _contentController.dispose();
    _contentFocus.dispose();
    _findQueryController.dispose();
    _findReplaceController.dispose();
    _findQueryFocus.dispose();
    _findReplaceFocus.dispose();
    super.dispose();
  }

  void _recomputeDirty() {
    final dirty = _titleController.text != _baselineTitle ||
        _contentController.text != _baselineContent;
    if (dirty != _dirty) {
      setState(() => _dirty = dirty);
      widget.binding?.onDirtyChanged?.call(dirty);
    }
  }

  Future<void> _loadRemoteNote() async {
    setState(() {
      _loadingRemote = true;
      _loadError = null;
    });
    final repository = ref.read(repositoryProvider);
    final id = _noteId;
    if (repository == null || id == null) {
      setState(() => _loadingRemote = false);
      return;
    }
    try {
      final note = await repository.fetchNote(id);
      if (!mounted) return;
      _titleController.text = note.title;
      _contentController.text = note.content;
      _noteType = note.noteType.isEmpty ? 'human' : note.noteType;
      _baselineTitle = note.title;
      _baselineContent = note.content;
      _lastSavedAt = note.updated;
      setState(() {
        _loadingRemote = false;
        _dirty = false;
      });
      _publishTitle();
      widget.binding?.onDirtyChanged?.call(false);
      widget.binding?.onPreviewChanged?.call(Note.snippetOf(note.content));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingRemote = false;
        _loadError = describeError(error);
      });
    }
  }

  /// 顶部轻提示：几秒后自动消失，不占用底部编辑区。
  void _showToast(String message, {bool error = false}) {
    if (!mounted) return;
    _toastTimer?.cancel();
    setState(() {
      _toastText = message;
      _toastIsError = error;
      _toastSeq++;
    });
    _toastTimer = Timer(
      error ? const Duration(milliseconds: 3200) : const Duration(milliseconds: 1800),
      () {
        if (!mounted) return;
        setState(() => _toastText = null);
      },
    );
  }

  Future<bool> _save() async {
    if (_saving) return false;
    final repository = ref.read(repositoryProvider);
    if (repository == null) {
      _showToast(S.notConfiguredMessage, error: true);
      return false;
    }
    setState(() => _saving = true);
    final title = _titleController.text.trim();
    final content = _contentController.text;
    try {
      final Note saved;
      if (_noteId == null) {
        saved = await repository.createNote(
          title: title.isEmpty ? null : title,
          content: content,
          noteType: 'human',
          notebookId: _notebookId,
        );
        _noteId = saved.id;
      } else {
        saved = await repository.updateNote(
          _noteId!,
          title: title,
          content: content,
        );
      }
      _baselineTitle = _titleController.text;
      _baselineContent = _contentController.text;
      _lastSavedAt = saved.updated ?? DateTime.now();
      _changed = true;
      if (widget.binding != null) {
        // 新建笔记首次保存：把草稿标签页绑定到真实笔记 id。
        widget.binding!.onNoteSaved?.call(saved.id);
        widget.binding!.onPreviewChanged?.call(Note.snippetOf(content));
        _publishTitle();
      }
      // 列表与容器信息都可能变化。
      ref.invalidate(allNotesProvider);
      ref.invalidate(notebooksProvider);
      if (_notebookId != null) {
        ref.invalidate(notesProvider(_notebookId));
      }
      if (!mounted) return true;
      setState(() {
        _saving = false;
        _dirty = false;
      });
      widget.binding?.onDirtyChanged?.call(false);
      _showToast(EditorStrings.savedToast);
      return true;
    } catch (error) {
      if (!mounted) return false;
      setState(() => _saving = false);
      _showToast('${EditorStrings.saveFailed}：${describeError(error)}', error: true);
      return false;
    }
  }

  Future<void> _delete() async {
    final id = _noteId;
    if (id == null) return;
    final confirmed = await showConfirmDialog(
      context,
      title: EditorStrings.deleteTitle,
      message: EditorStrings.deleteMessage,
      confirmLabel: EditorStrings.delete,
      destructive: true,
    );
    if (!confirmed) return;
    final repository = ref.read(repositoryProvider);
    if (repository == null) return;
    try {
      await repository.deleteNote(id);
      _changed = true;
      ref.invalidate(allNotesProvider);
      ref.invalidate(notebooksProvider);
      if (_notebookId != null) {
        ref.invalidate(notesProvider(_notebookId));
      }
      if (!mounted) return;
      _showToast(EditorStrings.deletedToast);
      if (widget.embedded) {
        // 笔记已删除：标签页无需再确认，直接关闭。
        widget.binding!.onClosed?.call();
      } else {
        _pop(_changed);
      }
    } catch (error) {
      _showToast(describeError(error), error: true);
    }
  }

  /// 把编辑中的内容包装成 [Note]，供共用操作（置顶 / 移动 / 复制）使用。
  Note? _currentNote() {
    final id = _noteId;
    if (id == null) return null;
    return Note(
      id: id,
      title: _titleController.text.trim(),
      content: _contentController.text,
      noteType: _noteType,
      created: null,
      updated: _lastSavedAt,
    );
  }

  late final NoteActions _noteActions = NoteActions(ref);

  bool get _pinned =>
      (ref.read(pinnedNotesProvider).valueOrNull ?? const <String>{}).contains(_noteId);

  Future<void> _togglePin() async {
    final note = _currentNote();
    if (note == null) return;
    final next = !_pinned;
    await _noteActions.setPinned(<String>[note.id], pinned: next);
    if (!mounted) return;
    _showToast(next ? NotesStrings.pinToast : NotesStrings.unpinToast);
  }

  Future<void> _duplicate() async {
    final note = _currentNote();
    if (note == null) return;
    setState(() => _actionBusy = true);
    try {
      // 先把草稿落盘，副本才是用户刚看到的内容。
      if (_dirty && !await _save()) return;
      await _noteActions.duplicate(note, notebookId: _notebookId);
      if (!mounted) return;
      _showToast(NotesStrings.duplicateToast);
    } catch (error) {
      if (!mounted) return;
      _showToast('${NotesStrings.duplicateFailed}：${describeError(error)}', error: true);
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  /// 把当前编辑内容导出成 PDF（前端本地排版，不经过后端）。
  ///
  /// 导出的是编辑器里**此刻**的内容（含未保存修改），而不是后端的旧正文：
  /// 用户点导出时看到的就是他要的那一版。正文为空时没有可导出的内容，
  /// 直接提示而不是生成一张空白页。
  Future<void> _exportPdf() async {
    final title = _titleController.text.trim().isEmpty
        ? EditorStrings.untitled
        : _titleController.text.trim();
    final markdown = _contentController.text;
    if (markdown.trim().isEmpty) {
      _showToast(PdfExportStrings.emptyNoteToast);
      return;
    }
    final options = await showPdfExportDialog(context, noteName: title);
    if (options == null || !mounted) return;
    setState(() => _actionBusy = true);
    try {
      final fonts = await NotePdfFonts.load();
      final bytes = await buildNotePdf(
        title: title,
        markdown: markdown,
        options: options,
        fonts: fonts,
      );
      final result = await saveNotePdf(
        bytes,
        fileName: pdfFileNameFor(title),
      );
      if (!mounted) return;
      switch (result.outcome) {
        case PdfExportOutcome.saved:
          _showToast(PdfExportStrings.savedToast(result.path ?? ''));
        case PdfExportOutcome.shared:
          _showToast(PdfExportStrings.sharedToast);
        case PdfExportOutcome.cancelled:
      }
    } catch (error) {
      if (!mounted) return;
      _showToast(
        '${PdfExportStrings.failedToast}：${describeError(error)}',
        error: true,
      );
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<void> _moveToNotebook() async {
    final note = _currentNote();
    if (note == null) return;
    final target = await showMoveToNotebookDialog(
      context,
      currentNotebookId: _notebookId,
    );
    if (target == null || !mounted) return;
    if (target.notebookId == _notebookId) {
      _showToast(NotesStrings.moveSameNotebookHint);
      return;
    }
    setState(() => _actionBusy = true);
    try {
      // 未保存的修改必须先落盘：移动 = 复制服务端正文 + 删除原笔记。
      if (_dirty && !await _save()) return;
      final outcome = await _noteActions.move(
        note,
        targetNotebookId: target.notebookId,
      );
      if (!mounted) return;
      setState(() {
        _noteId = outcome.note.id;
        _notebookId = target.notebookId;
      });
      // 改绑标签页（NoteActions.move 已按旧 id 改绑，这里兜底同步标题）。
      widget.binding?.onTitleChanged?.call(outcome.note.displayTitle);
      _showToast(NotesStrings.movedToToast(target.label));
    } catch (error) {
      if (!mounted) return;
      _showToast('${NotesStrings.moveFailed}：${describeError(error)}', error: true);
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<_LeaveAction> _confirmLeave() async {
    final result = await showDialog<_LeaveAction>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text(EditorStrings.unsavedTitle),
        content: const Text(EditorStrings.unsavedMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(_LeaveAction.cancel),
            child: const Text(S.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(_LeaveAction.discard),
            child: const Text(EditorStrings.unsavedDiscard),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: () => Navigator.of(dialogContext).pop(_LeaveAction.save),
            child: const Text(EditorStrings.unsavedSaveAndLeave),
          ),
        ],
      ),
    );
    return result ?? _LeaveAction.cancel;
  }

  /// 统一退出逻辑：处理未保存修改后带结果返回。
  ///
  /// 嵌入标签页时把关闭交给工作区：桌面标签条、快捷键、移动端标签总览
  /// 都走同一套未保存确认，行为保持一致。
  Future<void> _handleBack() async {
    if (_saving) return;
    // 查找栏展开时，返回 / 系统返回键先收起查找栏，而不是直接离开笔记。
    if (_findOpen) {
      _closeFind();
      return;
    }
    if (widget.embedded) {
      widget.binding!.onRequestClose?.call();
      return;
    }
    if (_dirty) {
      final action = await _confirmLeave();
      if (action == _LeaveAction.cancel) return;
      if (action == _LeaveAction.save) {
        final saved = await _save();
        if (!saved) return;
      }
    }
    _pop(_changed);
  }

  void _pop(bool changed) {
    if (!mounted) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Navigator.of(context).pop(changed);
    });
  }

  // ---------------------------------------------------------------------------
  // 视图模式与预览态编辑
  // ---------------------------------------------------------------------------

  void _setViewMode(EditorViewMode mode) {
    if (mode == _viewMode) return;
    // 查找依赖源码输入框的选区与底色高亮，离开源码视图就收起查找栏。
    if (_findOpen) _closeFind();
    // 切换前先让输入框失焦，确保实时预览里的段落编辑已提交。
    FocusScope.of(context).unfocus();
    // 阅读视图的高亮由滚动位置驱动，切过去之前先按当前光标算一个初值。
    final heading = mode == EditorViewMode.reading ? _currentHeadingIndex : -1;
    setState(() {
      _viewMode = mode;
      if (heading >= 0) _activeHeading = heading;
    });
  }

  /// 勾选任务列表复选框：直接改写整篇正文里的 `[ ]` / `[x]`。
  ///
  /// 正文控制器变化不一定触发本页重建（脏标记可能已经是 true），
  /// 因此显式 `setState`，让预览立即反映勾选结果。
  void _toggleTask(int index) {
    final next = MarkdownTasks.toggle(_contentController.text, index);
    if (next == null || next == _contentController.text) return;
    final selection = _contentController.selection;
    setState(() {
      _contentController.value = TextEditingValue(
        text: next,
        selection: selection.isValid ? selection : TextSelection.collapsed(offset: 0),
      );
    });
  }

  // ---------------------------------------------------------------------------
  // 查找与替换
  // ---------------------------------------------------------------------------

  /// 打开查找栏并聚焦查找框。
  void _openFind() {
    if (!_findOpen) {
      // 查找统一在源码视图里完成：实时预览 / 阅读视图里看不到源码选区与底色。
      FocusScope.of(context).unfocus();
      final selection = _contentController.selection;
      if (selection.isValid && !selection.isCollapsed) {
        final selected = selection.textInside(_contentController.text);
        // 只把单行选区带进查找框，避免把整段正文塞进单行输入框。
        if (selected.isNotEmpty && !selected.contains('\n')) {
          _findQueryController.text = selected;
        }
      }
      setState(() {
        _findOpen = true;
        _viewMode = EditorViewMode.source;
      });
      _refreshFindMatches();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _findQueryFocus.requestFocus();
    });
  }

  void _closeFind() {
    if (!_findOpen) return;
    _findQueryFocus.unfocus();
    _findReplaceFocus.unfocus();
    _contentController.highlights = const <TextRange>[];
    setState(() => _findOpen = false);
  }

  /// 查找栏里「代码块内」的匹配数，用于提示用户还有多少处默认不会被替换。
  int get _findCodeMatchCount =>
      _findMatches.where((match) => match.inCodeBlock).length;

  /// 重算匹配。
  ///
  /// [followSelection] 为 true 时把当前项对齐到光标附近（查询变化、正文变化、
  /// 替换之后都走这里），false 时只保留/夹住原下标。
  void _refreshFindMatches({bool followSelection = true}) {
    if (!_findOpen) return;
    final text = _contentController.text;
    final query = _findQueryController.text;
    final matches = NoteFindReplace.find(
      text,
      query,
      caseSensitive: _findCaseSensitive,
    );
    final selection = _contentController.selection;
    // 取选区靠近文首的一端：从选区打开查找时，命中的应该是选中的那一处。
    final cursor = selection.isValid ? selection.start : 0;
    var index = _findIndex;
    if (followSelection || index < 0 || index >= matches.length) {
      index = matches.isEmpty ? -1 : _nearestFindIndex(matches, cursor);
    }
    _findMatchesText = text;
    // 源码输入框据此把全部匹配铺底色，当前那处另有文本选区高亮。
    _contentController.highlights = _findOpen
        ? matches
              .map((match) => TextRange(start: match.start, end: match.end))
              .toList(growable: false)
        : const <TextRange>[];
    if (!mounted) return;
    setState(() {
      _findMatches = matches;
      _findIndex = index;
    });
  }

  /// 光标不在某处匹配内时，取它后面的第一处；到末尾则回到第一处。
  int _nearestFindIndex(List<NoteTextMatch> matches, int offset) {
    for (var i = 0; i < matches.length; i++) {
      if (matches[i].end > offset) return i;
    }
    return 0;
  }

  /// 正文变化（用户输入、替换、勾选任务）时重算匹配；选区变化不重算。
  void _handleFindSourceChanged() {
    if (!_findOpen) return;
    if (_contentController.text == _findMatchesText) return;
    _refreshFindMatches();
  }

  void _handleFindQueryChanged() {
    if (!_findOpen) return;
    _refreshFindMatches();
  }

  void _toggleFindCaseSensitive() {
    setState(() => _findCaseSensitive = !_findCaseSensitive);
    _refreshFindMatches();
  }

  void _setFindIncludeCodeBlocks(bool value) {
    setState(() => _findIncludeCodeBlocks = value);
  }

  /// 上一个 / 下一个匹配（循环）。
  void _findStep(int delta) {
    final count = _findMatches.length;
    if (count == 0) return;
    final base = _findIndex < 0 ? (delta > 0 ? -1 : 0) : _findIndex;
    var next = (base + delta) % count;
    if (next < 0) next += count;
    _selectFindMatch(next);
  }

  /// 选中一处匹配：写入选区并聚焦源码输入框（选区只有聚焦时才画高亮）。
  void _selectFindMatch(int index) {
    if (index < 0 || index >= _findMatches.length) return;
    final match = _findMatches[index];
    setState(() => _findIndex = index);
    _contentController.selection = TextSelection(
      baseOffset: match.start,
      extentOffset: match.end,
    );
    _contentFocus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _contentFocus.context
          ?.findAncestorStateOfType<EditableTextState>()
          ?.bringIntoView(TextPosition(offset: match.start));
    });
  }

  /// 替换当前匹配；代码块内的匹配需先打开「代码块内也替换」。
  void _replaceFindMatch() {
    final matches = _findMatches;
    if (matches.isEmpty) {
      _showToast(EditorStrings.findNoReplaceMatch, error: true);
      return;
    }
    final index = (_findIndex < 0 ? 0 : _findIndex).clamp(
      0,
      matches.length - 1,
    );
    final match = matches[index];
    if (match.inCodeBlock && !_findIncludeCodeBlocks) {
      _showToast(EditorStrings.findCodeBlockSkipped, error: true);
      _selectFindMatch(index);
      return;
    }
    final result = NoteFindReplace.replaceMatch(
      _contentController.text,
      match,
      _findReplaceController.text,
    );
    _contentController.value = TextEditingValue(
      text: result.text,
      selection: TextSelection.collapsed(offset: result.caret),
    );
    _refreshFindMatches();
    if (_findMatches.isNotEmpty) {
      _selectFindMatch(_findIndex < 0 ? 0 : _findIndex);
    }
  }

  /// 全部替换。
  ///
  /// 未勾选「代码块内也替换」时只动正文，跳过的处数会明确提示；
  /// 这是用户对「是否影响代码块」的决定，不要静默替换代码。
  void _replaceAllFindMatches() {
    final result = NoteFindReplace.replaceAll(
      text: _contentController.text,
      query: _findQueryController.text,
      replacement: _findReplaceController.text,
      caseSensitive: _findCaseSensitive,
      includeCodeBlocks: _findIncludeCodeBlocks,
    );
    if (result.replaced == 0) {
      _showToast(
        result.skippedCodeBlocks > 0
            ? EditorStrings.findReplaceSkippedOnly(result.skippedCodeBlocks)
            : EditorStrings.findNoReplaceMatch,
        error: true,
      );
      return;
    }
    final selection = _contentController.selection;
    final caret = (selection.isValid ? selection.extentOffset : 0).clamp(
      0,
      result.text.length,
    );
    _contentController.value = TextEditingValue(
      text: result.text,
      selection: TextSelection.collapsed(offset: caret),
    );
    _refreshFindMatches();
    _showToast(
      result.skippedCodeBlocks > 0
          ? EditorStrings.findReplacedSkipping(
              result.replaced,
              result.skippedCodeBlocks,
            )
          : EditorStrings.findReplaced(result.replaced),
    );
  }

  // ---------------------------------------------------------------------------
  // 大纲
  // ---------------------------------------------------------------------------

  /// 大纲在宽窗口里是否以右侧常驻侧栏展示（窄窗口改为底部弹出面板）。
  bool _outlineOpen = false;

  /// 大纲侧栏宽度（桌面端可拖拽左侧分隔条调整）。
  ///
  /// `null` 表示还没读到本机偏好，渲染时用 [OutlineLayout.defaultWidth]；
  /// 用户拖动后立即生效，松手时才写入 shared_preferences。
  double? _outlineWidth;

  /// 打开大纲侧栏时读取本机记住的宽度（读失败就保持默认值）。
  Future<void> _loadOutlineWidth() async {
    final width = await ref
        .read(panelLayoutStoreProvider)
        .loadOutlinePaneWidth();
    if (!mounted || width == null) return;
    setState(() => _outlineWidth = width);
  }

  /// 大纲侧栏可用的宽度范围：正文至少保留 [OutlineLayout.contentMinWidth]，
  /// 侧栏本身不小于 [OutlineLayout.minWidth]。
  ({double min, double max}) _outlineBounds() {
    // 侧栏在 ContentFrame 内，宽度受限宽后的正文区影响（见 build 里的
    // maxWidth），因此按限宽后的可用宽度算上限，避免把正文挤成负数。
    final frameWidth = math.min(
      MediaQuery.sizeOf(context).width,
      OutlineLayout.maxFrameWidth,
    );
    final max = (frameWidth - OutlineLayout.contentMinWidth).clamp(
      OutlineLayout.minWidth,
      OutlineLayout.maxWidth,
    );
    return (min: OutlineLayout.minWidth, max: max);
  }

  double _currentOutlineWidth() {
    final bounds = _outlineBounds();
    return (_outlineWidth ?? OutlineLayout.defaultWidth).clamp(
      bounds.min,
      bounds.max,
    );
  }

  void _resizeOutline(double width) {
    setState(() => _outlineWidth = width);
  }

  void _persistOutlineWidth() {
    final width = _outlineWidth;
    if (width == null) return;
    unawaited(
      ref.read(panelLayoutStoreProvider).saveOutlinePaneWidth(width),
    );
  }

  void _resetOutlineWidth() {
    setState(() => _outlineWidth = null);
    unawaited(ref.read(panelLayoutStoreProvider).saveOutlinePaneWidth(null));
  }

  /// 大纲跳转请求：每次点击都是新实例，实时预览据此滚动到对应段落。
  OutlineJumpRequest? _outlineJump;

  /// 当前大纲高亮项：编辑时跟随光标 / 选区，阅读时跟随滚动位置。
  int _activeHeading = -1;

  /// 正文控制器内容变化后重新解析标题。
  ///
  /// 光标移动/逐字符输入都会走到这里，长笔记全量解析会很贵，因此按正文缓存：
  /// 只有正文变了才重新扫描标题。
  List<MarkdownHeading> get _headings {
    final text = _contentController.text;
    if (text == _headingsCacheText) return _headingsCache;
    _headingsCacheText = text;
    _headingsCache = parseMarkdownHeadings(text);
    return _headingsCache;
  }

  String _headingsCacheText = '';
  List<MarkdownHeading> _headingsCache = const <MarkdownHeading>[];

  /// 正文光标 / 滚动位置变化时更新大纲高亮。
  void _syncActiveHeading(int? offset) {
    final index = activeHeadingIndex(_headings, offset);
    if (index == _activeHeading || !mounted) return;
    setState(() => _activeHeading = index);
  }

  /// 源码模式 / 实时预览里移动光标时同步大纲高亮；阅读视图自己按滚动位置算。
  ///
  /// 大纲没展开时不做任何事：这个监听挂每次按键，没必要为不可见的面板重建页面。
  void _handleCursorMoved() {
    if (!_outlineOpen || _viewMode == EditorViewMode.reading) return;
    final selection = _contentController.selection;
    _syncActiveHeading(selection.isValid ? selection.extentOffset : null);
  }

  /// 点击正文里的页内锚点（`[标题](#标题)`，即笔记自己写的目录）。
  ///
  /// 笔记正文的「目录」是普通 Markdown 链接，`#` 片段没有 scheme，渲染组件
  /// 只认识 `http/https` / 双链，以前点击没有任何反应（目录点不动）。
  /// 这里按标题表找到目标标题，再走与大纲相同的一套跳转逻辑。
  void _jumpToAnchor(String linkText, String fragment) {
    final heading = findHeadingByAnchor(_headings, fragment);
    if (heading == null) {
      _showToast(
        EditorStrings.anchorNotFound(
          linkText.isEmpty ? fragment : linkText,
        ),
        error: true,
      );
      return;
    }
    _jumpToHeading(heading);
  }

  /// 点击大纲里的标题：滚动 / 定位到该标题。
  ///
  /// - 源码模式：把光标放到标题正文处并聚焦，再让输入框把它滚进视野；
  /// - 实时预览：交给 [LivePreviewEditor] 滚动到该段；
  /// - 阅读视图：按标题分节渲染，直接滚动到该节的 Key。
  void _jumpToHeading(MarkdownHeading heading) {
    switch (_viewMode) {
      case EditorViewMode.source:
        final offset = heading.textStart.clamp(
          0,
          _contentController.text.length,
        );
        _contentController.selection = TextSelection.collapsed(offset: offset);
        _contentFocus.requestFocus();
        // 输入框已经聚焦时，程序化改选区不会触发框架的「滚动到光标」，
        // 这里直接用 EditableTextState 的公开 API 定位（重新聚焦会闪键盘）。
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _contentFocus.context
              ?.findAncestorStateOfType<EditableTextState>()
              ?.bringIntoView(TextPosition(offset: offset));
        });
      case EditorViewMode.live:
        setState(() {
          _outlineJump = OutlineJumpRequest(heading.offset);
          _activeHeading = _headings.indexOf(heading);
        });
      case EditorViewMode.reading:
        setState(() => _activeHeading = _headings.indexOf(heading));
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final target = _sectionContextFor(heading.offset);
          if (target == null) return;
          Scrollable.ensureVisible(
            target,
            alignment: 0.02,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
          );
        });
    }
  }

  /// 阅读视图里每一节的 key：按该节起始偏移量索引，供大纲跳转定位。
  final Map<int, GlobalKey> _sectionKeys = <int, GlobalKey>{};

  /// 找到包含 [offset] 的那一节的 BuildContext。
  ///
  /// 正常情况下标题行自己就是节首（[MarkdownSourceMap] 会在标题处切块），
  /// 但标题紧贴上一段、没有空行时，它会被并进上一节；这里回退到那一节，
  /// 保证「点了总能跳过去」。
  BuildContext? _sectionContextFor(int offset) {
    final exact = _sectionKeys[offset]?.currentContext;
    if (exact != null) return exact;
    int? nearest;
    for (final start in _sectionKeys.keys) {
      if (start <= offset && (nearest == null || start > nearest)) {
        nearest = start;
      }
    }
    return nearest == null ? null : _sectionKeys[nearest]?.currentContext;
  }

  /// 大纲是否以右侧常驻侧栏展示。
  bool get _outlineIsSidebar => Responsive.useOutlineSidebar(context);

  /// 大纲按钮：宽窗口开合侧栏，窄窗口弹出底部面板（选中标题后关闭面板）。
  Future<void> _toggleOutline() async {
    final headings = _headings;
    final active = _currentHeadingIndex;
    if (_outlineIsSidebar) {
      final opening = !_outlineOpen;
      setState(() => _outlineOpen = opening);
      // 首次打开时再读本机记住的栏宽：没必要在每次进编辑器都摸一遍存储。
      if (opening && _outlineWidth == null) unawaited(_loadOutlineWidth());
      return;
    }
    final picked = await showNotesOutlineSheet(
      context,
      headings: headings,
      activeIndex: active,
    );
    if (picked == null || !mounted) return;
    _jumpToHeading(picked);
  }

  /// 当前高亮项：编辑视图按光标所在行，阅读视图按滚动位置维护的 [_activeHeading]。
  int get _currentHeadingIndex {
    if (_viewMode == EditorViewMode.reading) return _activeHeading;
    final selection = _contentController.selection;
    if (!selection.isValid) return -1;
    return activeHeadingIndex(_headings, selection.extentOffset);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 订阅置顶集合：菜单里的「置顶 / 取消置顶」文案要跟着立即变化。
    ref.watch(pinnedNotesProvider);
    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleBack();
      },
      child: CallbackShortcuts(
        // 桌面端习惯：Ctrl/Cmd + S 保存（回车仍由输入框自己处理）。
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): _save,
          const SingleActivator(LogicalKeyboardKey.keyS, meta: true): _save,
          const SingleActivator(LogicalKeyboardKey.keyF, control: true): _openFind,
          const SingleActivator(LogicalKeyboardKey.keyF, meta: true): _openFind,
          // Esc 只在查找栏展开时拦截，其余时候不会吞掉别的返回操作。
          if (_findOpen)
            const SingleActivator(LogicalKeyboardKey.escape): _closeFind,
        },
        child: Scaffold(
        appBar: AppBar(
          // 标签页里没有「返回」，用关闭标签页替代；独立路由保留返回按钮。
          leading: IconButton(
            tooltip: widget.embedded ? WorkspaceStrings.closeTab : S.back,
            icon: Icon(
              widget.embedded ? Icons.close_rounded : Icons.arrow_back_rounded,
            ),
            onPressed: _handleBack,
          ),
          title: Text(
            _noteId == null ? EditorStrings.newNote : EditorStrings.editTitle,
          ),
          actions: [
            PopupMenuButton<EditorViewMode>(
              tooltip: EditorStrings.switchMode,
              initialValue: _viewMode,
              onSelected: _setViewMode,
              icon: Icon(
                switch (_viewMode) {
                  EditorViewMode.live => Icons.edit_note_rounded,
                  EditorViewMode.source => Icons.code_rounded,
                  EditorViewMode.reading => Icons.visibility_outlined,
                },
              ),
              itemBuilder: (context) => const [
                PopupMenuItem(
                  value: EditorViewMode.live,
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.edit_note_rounded),
                    title: Text(EditorStrings.modeLive),
                  ),
                ),
                PopupMenuItem(
                  value: EditorViewMode.source,
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.code_rounded),
                    title: Text(EditorStrings.modeSource),
                  ),
                ),
                PopupMenuItem(
                  value: EditorViewMode.reading,
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.visibility_outlined),
                    title: Text(EditorStrings.modeReading),
                  ),
                ),
              ],
            ),
            // 大纲入口：宽窗口直接开合右侧侧栏，窄窗口用底部弹出面板。
            IconButton(
              tooltip: _outlineOpen && _outlineIsSidebar
                  ? EditorStrings.outlineHide
                  : EditorStrings.outlineTooltip,
              isSelected: _outlineOpen && _outlineIsSidebar,
              onPressed: _toggleOutline,
              icon: const Icon(Icons.toc_rounded),
            ),
            // 查找 / 替换：命中后自动切到源码视图（底色与选区高亮都在源码里）。
            IconButton(
              tooltip: EditorStrings.findReplaceTooltip,
              isSelected: _findOpen,
              onPressed: _openFind,
              icon: const Icon(Icons.search_rounded),
            ),
            Badge(
              isLabelVisible: _dirty,
              smallSize: 8,
              child: IconButton(
                tooltip: EditorStrings.saveShortcut,
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save_rounded),
              ),
            ),
            if (_noteId != null)
              PopupMenuButton<_EditorAction>(
                tooltip: S.more,
                enabled: !_actionBusy,
                onSelected: (action) {
                  switch (action) {
                    case _EditorAction.pin:
                      _togglePin();
                    case _EditorAction.move:
                      _moveToNotebook();
                    case _EditorAction.duplicate:
                      _duplicate();
                    case _EditorAction.exportPdf:
                      _exportPdf();
                    case _EditorAction.delete:
                      _delete();
                  }
                },
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: _EditorAction.pin,
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        _pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                      ),
                      title: Text(_pinned ? NotesStrings.unpin : NotesStrings.pin),
                      subtitle: const Text(
                        NotesStrings.pinLocalOnlyHint,
                        style: TextStyle(fontSize: 10),
                      ),
                    ),
                  ),
                  const PopupMenuItem(
                    value: _EditorAction.move,
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.drive_file_move_outlined),
                      title: Text(NotesStrings.moveToNotebook),
                    ),
                  ),
                  const PopupMenuItem(
                    value: _EditorAction.duplicate,
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.content_copy_rounded),
                      title: Text(NotesStrings.duplicate),
                    ),
                  ),
                  const PopupMenuItem(
                    value: _EditorAction.exportPdf,
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.picture_as_pdf_outlined),
                      title: Text(PdfExportStrings.menuItem),
                    ),
                  ),
                  const PopupMenuDivider(),
                  const PopupMenuItem(
                    value: _EditorAction.delete,
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.delete_outline_rounded),
                      title: Text(EditorStrings.delete),
                    ),
                  ),
                ],
              ),
            const SizedBox(width: 4),
          ],
        ),
        // 桌面/横屏宽窗口里给正文限宽并居中，避免超长行难以阅读；
        // 大纲侧栏打开时放宽上限，避免两栏一起被夹得过窄。
        body: Stack(
          children: [
            Positioned.fill(
              child: ContentFrame(
                maxWidth: _outlineOpen && _outlineIsSidebar
                    ? OutlineLayout.maxFrameWidth
                    : 1100,
                child: _buildOutlineScaffold(scheme),
              ),
            ),
            // 保存等轻量反馈从底部挪到顶部：小尺寸、半透明、不拦截点击，
            // 避免遮住正在编辑的正文。
            Positioned(
              top: 8,
              left: 12,
              right: 12,
              child: IgnorePointer(child: _buildToast(scheme)),
            ),
          ],
        ),
        ),
      ),
    );
  }

  /// 顶部轻提示横幅：紧凑、半透明，进出场带淡入与轻微下移。
  Widget _buildToast(ColorScheme scheme) {
    final message = _toastText;
    final background = _toastIsError
        ? scheme.errorContainer.withValues(alpha: 0.9)
        : scheme.inverseSurface.withValues(alpha: 0.8);
    final foreground = _toastIsError
        ? scheme.onErrorContainer
        : scheme.onInverseSurface;
    return Center(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, -0.6),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        ),
        child: message == null
            ? const SizedBox.shrink()
            : Container(
                key: ValueKey<int>(_toastSeq),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: background,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _toastIsError
                          ? Icons.error_outline_rounded
                          : Icons.check_circle_outline_rounded,
                      size: 14,
                      color: foreground,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        message,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.labelMedium?.copyWith(
                              color: foreground,
                              height: 1.3,
                            ),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  /// 正文 + 大纲侧栏。
  ///
  /// 大纲是「按需打开」的：常驻会挤压正文，且大多数短笔记用不到。
  /// 桌面端可拖拽两栏之间的分隔条调宽侧栏（宽度按本设备偏好记住）。
  Widget _buildOutlineScaffold(ColorScheme scheme) {
    final sidebar = _outlineOpen && _outlineIsSidebar;
    if (!sidebar) return _buildBody(scheme);
    final bounds = _outlineBounds();
    final width = _currentOutlineWidth();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: _buildBody(scheme)),
        ResizableDivider(
          key: const ValueKey<String>('outline-pane-divider'),
          width: width,
          minWidth: bounds.min,
          maxWidth: bounds.max,
          dragEdge: ResizeEdge.right,
          tooltip: EditorStrings.outlineResizeTooltip,
          semanticLabel: EditorStrings.outlineResizeTooltip,
          onWidthChanged: _resizeOutline,
          onWidthChangeEnd: _persistOutlineWidth,
          onReset: _resetOutlineWidth,
        ),
        SizedBox(
          width: width,
          child: NotesOutlinePanel(
            headings: _headings,
            activeIndex: _currentHeadingIndex,
            padded: true,
            onClose: () => setState(() => _outlineOpen = false),
            onJump: _jumpToHeading,
          ),
        ),
      ],
    );
  }

  Widget _buildBody(ColorScheme scheme) {
    if (_loadError != null) {
      return AppErrorView(
        title: EditorStrings.loadErrorTitle,
        message: _loadError!,
        onRetry: _loadRemoteNote,
      );
    }
    if (_loadingRemote) {
      return const AppLoadingView(message: S.loading);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_findOpen)
          NoteFindReplaceBar(
            queryController: _findQueryController,
            replacementController: _findReplaceController,
            queryFocusNode: _findQueryFocus,
            replacementFocusNode: _findReplaceFocus,
            matchCount: _findMatches.length,
            currentIndex: _findIndex,
            codeMatchCount: _findCodeMatchCount,
            caseSensitive: _findCaseSensitive,
            includeCodeBlocks: _findIncludeCodeBlocks,
            onPrevious: () => _findStep(-1),
            onNext: () => _findStep(1),
            onReplace: _replaceFindMatch,
            onReplaceAll: _replaceAllFindMatches,
            onToggleCaseSensitive: _toggleFindCaseSensitive,
            onIncludeCodeBlocksChanged: _setFindIncludeCodeBlocks,
            onClose: _closeFind,
          ),
        Expanded(
          child: switch (_viewMode) {
            EditorViewMode.live => _buildLivePreview(),
            EditorViewMode.source => _buildEditor(scheme),
            EditorViewMode.reading =>
              _splitPane ? _buildReadingSplit() : _buildPreview(),
          },
        ),
        if (_viewMode == EditorViewMode.source)
          MarkdownToolbar(controller: _contentController, focusNode: _contentFocus),
      ],
    );
  }

  /// 笔记标题 + 保存状态 + 字数统计。
  ///
  /// 这个头部放在**正文滚动区内部**（而不是固定在页面顶部）：滚轮滚走时标题
  /// 与状态行也一起滚出视口，长笔记因此能多看到几行正文（参考 Obsidian）。
  /// 水平内边距由父级滚动区统一提供（三个视图都是 20），这里只负责纵向间距。
  ///
  /// [editable] 为 false（阅读视图）时标题渲染成纯文本：阅读视图是只读的，
  /// 而且 [TextField] 放进 [SelectionArea] 里会和整页选区抢手势。
  Widget _buildNoteHeader(ColorScheme scheme, {required bool editable}) {
    final titleStyle = Theme.of(context).textTheme.titleLarge?.copyWith(
      fontWeight: FontWeight.w600,
    );
    final onSurfaceVariant = Theme.of(
      context,
    ).textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: editable
              ? TextField(
                  controller: _titleController,
                  style: titleStyle,
                  textInputAction: TextInputAction.next,
                  maxLines: null,
                  decoration: InputDecoration(
                    hintText: EditorStrings.titleHint,
                    filled: false,
                    isDense: true,
                    contentPadding: EdgeInsets.zero,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                )
              : Text(
                  _titleController.text.trim().isEmpty
                      ? EditorStrings.untitled
                      : _titleController.text.trim(),
                  style: titleStyle,
                ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 10),
          child: Row(
            children: [
              if (_dirty) ...[
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  EditorStrings.unsavedBadge,
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: scheme.primary),
                ),
              ] else
                Text(
                  _lastSavedAt == null
                      ? EditorStrings.neverSaved
                      : '${EditorStrings.savedAt} ${Formatters.dateTime(_lastSavedAt)}',
                  style: onSurfaceVariant,
                ),
              const Spacer(),
              // 实时预览的就地编辑不会逐字符重建本页，用监听保证字数实时。
              ListenableBuilder(
                listenable: _contentController,
                builder: (context, _) => Text(
                  EditorStrings.charCount(_contentController.text.length),
                  style: onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
      ],
    );
  }

  Widget _buildEditor(ColorScheme scheme) {
    // 源码模式的滚动必须由**外层** SingleChildScrollView 负责。
    //
    // 不能给 expands 的 TextField 加大 contentPadding：InputDecorator 会把它从
    // 输入区高度里扣掉，可编辑视口会永久缩到半屏（长文档只能在一半高度里编辑）。
    // 这里让输入框至少铺满视口、随正文自然长高，外层再多留半个视口，
    // 整页因此能多滚半个屏幕，最后一行才能停在中间。
    return EditorScrollTail(
      base: 16,
      // 输入框自己的 contentPadding.bottom，外层不再重复补这部分留白。
      innerBottom: 16,
      builder: (context, metrics) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 0, 20, metrics.bottomInset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 标题与状态行随正文一起滚动，不吸附在页面顶部。
            _buildNoteHeader(scheme, editable: true),
            ConstrainedBox(
              // 内容比视口短时输入框也铺满整屏：点空白处同样能聚焦继续写。
              constraints: BoxConstraints(minHeight: metrics.viewportExtent),
              child: TextField(
                controller: _contentController,
                focusNode: _contentFocus,
                maxLines: null,
                // 输入框随正文长高，内部不再滚动（滚动交给外层），
                // 光标移动时框架会把它滚进外层视口。
                textAlignVertical: TextAlignVertical.top,
                keyboardType: TextInputType.multiline,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 14.5,
                  height: 1.65,
                ),
                decoration: InputDecoration(
                  hintText: EditorStrings.contentHint,
                  filled: false,
                  isDense: true,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 16),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 进入源码模式并聚焦正文（空笔记的「开始书写」入口）。
  void _startWriting() {
    setState(() => _viewMode = EditorViewMode.source);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _contentFocus.requestFocus();
    });
  }

  /// 实时预览：渲染态 + 点按段落就地编辑。
  ///
  /// 正文为空（例如新建笔记）时没有可点按的段落，在标题下方展示「开始书写」
  /// 入口，点击进入源码模式；不随内容自动切换，避免输入首字时界面跳变、光标丢失。
  Widget _buildLivePreview() {
    final empty = _contentController.text.trim().isEmpty;
    return LivePreviewEditor(
      controller: _contentController,
      onToggleTask: _toggleTask,
      onBlockActivated: (block) => _syncActiveHeading(block.start),
      jump: _outlineJump,
      onTapAnchor: _jumpToAnchor,
      header: _buildNoteHeader(Theme.of(context).colorScheme, editable: true),
      empty: empty ? _EmptyDraftPrompt(onStart: _startWriting) : null,
    );
  }

  /// 宽屏下实时预览 / 阅读视图右侧并排一栏（桌面端左右对照更顺手）。
  bool get _splitPane => Responsive.useEditorSplit(context);

  /// 阅读视图 + 右侧「原始 Markdown」只读对照。
  Widget _buildReadingSplit() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(flex: 6, child: _buildPreview()),
        const VerticalDivider(width: 1),
        Expanded(
          flex: 5,
          child: _buildPane(
            EditorStrings.paneSource,
            EditorScrollTail(
              base: 40,
              builder: (context, metrics) => SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(20, 8, 20, metrics.bottomInset),
                child: SelectableText(
                  _contentController.text,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 13.5,
                    height: 1.65,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 分栏的一栏：顶部小标题 + 内容。
  Widget _buildPane(String title, Widget child) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
          child: Text(
            title,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  letterSpacing: 0.6,
                ),
          ),
        ),
        Expanded(child: child),
      ],
    );
  }

  Widget _buildPreview() {
    final content = _contentController.text;
    final scheme = Theme.of(context).colorScheme;
    if (content.trim().isEmpty) {
      // 空笔记也要能看到笔记名（它同样随滚动区走），下方提示正文为空。
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildNoteHeader(scheme, editable: false),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Text(
                EditorStrings.emptyPreview,
                textAlign: TextAlign.center,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      );
    }
    // 阅读视图按标题分节：每节挂 Key 供大纲跳转，并在滚动时刷新大纲高亮。
    final sections = splitMarkdownSections(content);
    // 正文被编辑后偏移量会整体变化：清掉已经不存在的节的 Key，避免 Map 无限增长。
    final offsets = {for (final section in sections) section.start};
    _sectionKeys.removeWhere((offset, _) => !offsets.contains(offset));
    // 阅读视图按标题分成多节渲染，但选区必须由**一个** SelectionArea 统一管理，
    // 否则跨节拖选只能选中当前节（每节各有一个独立选区）。
    return SelectionArea(
      child: NotificationListener<ScrollNotification>(
        onNotification: _handlePreviewScroll,
        // 末尾留半个视口：最后一行才能继续上滚到屏幕中间（同 Obsidian）。
        child: EditorScrollTail(
          base: 40,
          builder: (context, metrics) => SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, 0, 20, metrics.bottomInset),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 阅读视图是只读的：标题渲染成纯文本（放进 TextField 会与
                // 整页 SelectionArea 抢手势），同样随正文一起滚走。
                _buildNoteHeader(scheme, editable: false),
                const SizedBox(height: 16),
                for (var i = 0; i < sections.length; i++)
                  Padding(
                    // 分节后两个 MarkdownBody 之间没有块间距，补上与原渲染一致的 8。
                    padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
                    child: KeyedSubtree(
                      key: _sectionKeys.putIfAbsent(
                        sections[i].start,
                        () => GlobalKey(debugLabel: 'section-${sections[i].start}'),
                      ),
                      child: MarkdownView(
                        content: sections[i].markdown,
                        taskStartIndex: sections[i].taskOffset,
                        onToggleTask: _toggleTask,
                        onTapAnchor: _jumpToAnchor,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 阅读视图滚动时按「滚过视口顶部的最后一个标题」更新大纲高亮。
  bool _handlePreviewScroll(ScrollNotification notification) {
    if (_viewMode != EditorViewMode.reading || notification.depth != 0) {
      return false;
    }
    final headings = _headings;
    if (headings.isEmpty) return false;
    // 视口顶边：标题滚到它上方之后，下一个标题才算「当前所在位置」。
    final viewport = notification.context?.findRenderObject();
    final viewportTop = viewport is RenderBox && viewport.hasSize
        ? viewport.localToGlobal(Offset.zero).dy
        : 0.0;
    var current = -1;
    for (var i = 0; i < headings.length; i++) {
      final target = _sectionKeys[headings[i].offset]?.currentContext;
      final box = target?.findRenderObject();
      if (box is! RenderBox || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero).dy;
      // 允许 16 的余量：标题刚好压在视口顶边时仍算当前标题。
      if (top <= viewportTop + 16) {
        current = i;
      } else {
        break;
      }
    }
    if (current != _activeHeading) {
      setState(() => _activeHeading = current);
    }
    return false;
  }
}

/// 正文控制器 + 查找高亮。
///
/// [TextField] 通过 `controller.buildTextSpan` 取要绘制的富文本：在查找栏展开时
/// 把每一处匹配铺一层浅底色，用户不用逐处点「下一个」也能看到全篇命中位置。
/// 当前那处由文本选区负责（蓝底），所以这里不再区分「当前匹配」。
class _FindHighlightController extends TextEditingController {
  _FindHighlightController({super.text});

  /// 需要高亮的源码区间；只在查找栏展开时有值。
  List<TextRange> highlights = const <TextRange>[];

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final source = text;
    if (highlights.isEmpty || source.isEmpty) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final ranges = <TextRange>[];
    for (final range in highlights) {
      final start = range.start.clamp(0, source.length);
      final end = range.end.clamp(start, source.length);
      if (end > start) ranges.add(TextRange(start: start, end: end));
    }
    if (ranges.isEmpty) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final highlightStyle = TextStyle(
      backgroundColor: scheme.primary.withValues(alpha: 0.22),
    );
    const composingStyle = TextStyle(decoration: TextDecoration.underline);
    final composing = withComposing && value.isComposingRangeValid
        ? value.composing
        : TextRange.empty;

    // 以所有区间端点切段，逐段判断是否命中高亮 / 正在输入法组词。
    final cuts = <int>{0, source.length};
    for (final range in ranges) {
      cuts
        ..add(range.start)
        ..add(range.end);
    }
    if (composing.isValid && !composing.isCollapsed) {
      cuts
        ..add(composing.start.clamp(0, source.length))
        ..add(composing.end.clamp(0, source.length));
    }
    final points = cuts.toList()..sort();
    final children = <TextSpan>[];
    for (var i = 0; i + 1 < points.length; i++) {
      final start = points[i];
      final end = points[i + 1];
      if (end <= start) continue;
      final highlighted = ranges.any(
        (range) => range.start <= start && range.end >= end,
      );
      final composingHere = composing.isValid &&
          !composing.isCollapsed &&
          composing.start <= start &&
          composing.end >= end;
      TextStyle? childStyle;
      if (highlighted && composingHere) {
        childStyle = highlightStyle.merge(composingStyle);
      } else if (highlighted) {
        childStyle = highlightStyle;
      } else if (composingHere) {
        childStyle = composingStyle;
      }
      children.add(
        TextSpan(text: source.substring(start, end), style: childStyle),
      );
    }
    return TextSpan(style: style, children: children);
  }
}

/// 空笔记的实时预览占位：引导用户进入源码模式开始书写。
class _EmptyDraftPrompt extends StatelessWidget {
  const _EmptyDraftPrompt({required this.onStart});

  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.edit_note_rounded, size: 44, color: scheme.primary),
            const SizedBox(height: 14),
            Text(
              EditorStrings.emptyPreview,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onStart,
              icon: const Icon(Icons.edit_rounded),
              label: const Text(EditorStrings.startWriting),
            ),
          ],
        ),
      ),
    );
  }
}
