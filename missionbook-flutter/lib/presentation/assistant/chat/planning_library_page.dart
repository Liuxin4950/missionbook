import '../../widgets/app_notice.dart';
import 'dart:async';
import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../application/platform/platform_ports.dart';
import '../../../application/assistant/planning_library.dart';
import '../../../application/errors/user_error_message.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_expansion.dart';
import '../../widgets/app_inputs.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/desktop_drop_overlay.dart';
import 'planning_html_preview_page.dart';
import 'planning_library_preview.dart';

/// 导出资料空间文件并弹出保存位置/失败提示。
Future<void> exportLibraryFileWithFeedback(
  BuildContext context,
  PlanningLibrary library,
  String fileId,
) async {
  final messenger = AppNotice.maybeOf(context);
  try {
    final result = await library.exportFile(fileId);
    if (result != null && messenger != null) {
      messenger.show(result);
    }
  } catch (error) {
    if (messenger != null) {
      messenger.show(userErrorMessage(error, fallback: '导出失败，请重试'));
    }
  }
}

enum _LibraryCategory {
  all('全部'),
  document('文档'),
  sheetOrSlide('表格与演示'),
  text('文本与代码'),
  image('图像'),
  other('其他文件');

  const _LibraryCategory(this.label);
  final String label;

  bool matches(String? kind) => switch (this) {
    _LibraryCategory.all => true,
    _LibraryCategory.document =>
      kind == 'pdf' || kind == 'office_docx' || kind == 'ebook_epub',
    _LibraryCategory.sheetOrSlide =>
      kind == 'office_xlsx' || kind == 'office_pptx',
    _LibraryCategory.text => kind == 'text',
    _LibraryCategory.image => kind == 'image',
    _LibraryCategory.other =>
      kind == null ||
          kind == 'binary' ||
          (kind != 'pdf' &&
              kind != 'office_docx' &&
              kind != 'ebook_epub' &&
              kind != 'office_xlsx' &&
              kind != 'office_pptx' &&
              kind != 'text' &&
              kind != 'image'),
  };
}

class PlanningLibraryPage extends StatelessWidget {
  const PlanningLibraryPage({super.key, required this.library});
  final PlanningLibrary library;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const AppTopBar(title: '资料空间'),
    body: PlanningLibraryWorkspace(
      library: library,
      onReferenceFile: (file) => Navigator.of(context).pop(file),
      onReferenceFiles: (files) => Navigator.of(context).pop(files),
    ),
  );
}

class PlanningLibraryWorkspace extends StatefulWidget {
  const PlanningLibraryWorkspace({
    super.key,
    required this.library,
    this.embedded = false,
    this.onReferenceFile,
    this.onReferenceFiles,
  });

  final PlanningLibrary library;
  final bool embedded;
  final ValueChanged<Map<String, Object?>>? onReferenceFile;
  final ValueChanged<List<Map<String, Object?>>>? onReferenceFiles;

  @override
  State<PlanningLibraryWorkspace> createState() =>
      _PlanningLibraryWorkspaceState();
}

class _PlanningLibraryWorkspaceState extends State<PlanningLibraryWorkspace> {
  final _files = <Map<String, Object?>>[];
  final _search = TextEditingController();
  Timer? _searchDebounce;
  String _query = '';
  _LibraryCategory _category = _LibraryCategory.all;
  String _sort = 'updated_desc';
  int _totalCount = 0;
  int _totalBytes = 0;
  int? _next = 0;
  bool _busy = false;
  String? _failure;
  bool _selecting = false;
  final _selectedIds = <String>{};

  bool get _canReference =>
      widget.onReferenceFile != null || widget.onReferenceFiles != null;

  List<Map<String, Object?>> get _selectedFiles => [
    for (final file in _files)
      if (_selectedIds.contains(file['fileId'] as String?)) file,
  ];

  void _enterSelectionWith(Map<String, Object?> file) {
    final id = file['fileId'] as String?;
    if (id == null) return;
    setState(() {
      _selecting = true;
      _selectedIds.add(id);
    });
  }

  void _toggleSelection(Map<String, Object?> file) {
    final id = file['fileId'] as String?;
    if (id == null) return;
    setState(() {
      if (!_selectedIds.remove(id)) {
        _selectedIds.add(id);
      }
    });
  }

  void _exitSelection() {
    setState(() {
      _selecting = false;
      _selectedIds.clear();
    });
  }

  void _toggleSelectAllVisible(List<Map<String, Object?>> visible) {
    final visibleIds = [
      for (final file in visible)
        if (file['fileId'] is String) file['fileId'] as String,
    ];
    final allSelected =
        visibleIds.isNotEmpty && visibleIds.every(_selectedIds.contains);
    setState(() {
      if (allSelected) {
        _selectedIds.removeAll(visibleIds);
      } else {
        _selectedIds.addAll(visibleIds);
      }
    });
  }

  void _referenceSelectedFiles() {
    final chosen = _selectedFiles;
    if (chosen.isEmpty) return;
    _exitSelection();
    if (widget.onReferenceFiles != null) {
      widget.onReferenceFiles!(chosen);
    } else if (widget.onReferenceFile != null) {
      for (final file in chosen) {
        widget.onReferenceFile!(file);
      }
    }
  }

  Future<void> _confirmBatchDelete() async {
    final chosen = _selectedFiles;
    if (chosen.isEmpty) return;
    final confirmed = await AppConfirmDialog.show(
      context: context,
      title: '批量删除资料库副本',
      message: '将删除已选的 ${chosen.length} 个资料副本、解析结果和阅读位置。',
      confirmText: '删除',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await _run(() async {
      for (final file in chosen) {
        final id = file['fileId'] as String?;
        final name = file['name'] as String? ?? '';
        if (id != null) {
          await widget.library.delete(id, name);
        }
      }
    });
    if (mounted && _failure == null) {
      _exitSelection();
      await _load(first: true);
    }
  }

  List<Map<String, Object?>> get _visibleFiles => [
    for (final file in _files)
      if (_category.matches(file['kind'] as String?)) file,
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    setState(() {});
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 220), () {
      if (!mounted) return;
      _query = value.trim();
      unawaited(_load(first: true));
    });
  }

  Future<void> _load({bool first = false}) async {
    if (_busy) return;
    final offset = first ? 0 : _next;
    if (offset == null) return;
    await _run(() async {
      final page = await widget.library.list(
        offset,
        query: _query.isEmpty ? null : _query,
        category: _category == _LibraryCategory.all ? null : _category.name,
        sort: _sort,
      );
      if (!mounted) return;
      setState(() {
        if (first) _files.clear();
        _files.addAll((page['files'] as List).cast<Map<String, Object?>>());
        _next = page['nextOffset'] as int?;
        _totalCount = page['total'] as int? ?? _files.length;
        _totalBytes = page['totalBytes'] as int? ?? _totalBytes;
      });
    });
  }

  Future<void> _run(Future<void> Function() work) async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      await work();
    } catch (error) {
      if (mounted) {
        setState(
          () => _failure = userErrorMessage(error, fallback: '读取资料空间失败，请重试'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    await _run(() async {
      await widget.library.pickMany();
    });
    if (mounted && _failure == null) await _load(first: true);
  }

  Future<void> _createNote() async {
    final saved = await showAppDialog<({String name, String content})>(
      context: context,
      builder: (_) => const _CreateNoteDialog(),
    );
    if (saved == null || !mounted) return;
    await _run(() async {
      await widget.library.saveTextFile(saved.name, saved.content);
    });
    if (mounted && _failure == null) {
      showAppNotice(context, '已保存「${saved.name}」到资料空间');
      await _load(first: true);
    }
  }

  Future<void> _importPaths(List<String> paths) async {
    if (paths.isEmpty) return;
    var imported = 0;
    var skipped = 0;
    await _run(() async {
      for (final path in paths) {
        try {
          await widget.library.importFromPath(path);
          imported++;
        } on FormatException catch (error) {
          if (error.message.contains('不是有效文件') ||
              error.message.contains('文件夹')) {
            skipped++;
          } else {
            rethrow;
          }
        }
      }
    });
    if (mounted && _failure == null) {
      final parts = <String>[
        if (imported > 0) '已存入 $imported 个文件到资料空间',
        if (skipped > 0) '跳过 $skipped 个非普通文件/文件夹',
      ];
      if (parts.isNotEmpty) {
        showAppNotice(context, parts.join('；'));
      }
      if (imported > 0) await _load(first: true);
    }
  }

  IconData _kindIcon(String? kind) => switch (kind) {
    'pdf' => Icons.picture_as_pdf_outlined,
    'image' => Icons.image_outlined,
    'office_docx' => Icons.article_outlined,
    'office_xlsx' => Icons.table_chart_outlined,
    'office_pptx' => Icons.slideshow_outlined,
    'ebook_epub' => Icons.menu_book_outlined,
    'text' => Icons.code_outlined,
    _ => Icons.insert_drive_file_outlined,
  };

  Future<void> _open(Map<String, Object?> file) async {
    final selected = await Navigator.of(context).push<Map<String, Object?>>(
      MaterialPageRoute(
        builder: (_) => PlanningLibraryReaderPage(
          library: widget.library,
          id: file['fileId'] as String,
          title: file['name'] as String,
        ),
      ),
    );
    if (!mounted) return;
    if (selected != null) {
      widget.onReferenceFile?.call(selected);
      return;
    }
    await _load(first: true);
  }

  Future<void> _export(Map<String, Object?> file) async {
    final id = file['fileId'] as String?;
    if (id == null) return;
    await exportLibraryFileWithFeedback(context, widget.library, id);
  }

  Future<void> _confirmDelete(Map<String, Object?> file) async {
    final name = file['name'] as String;
    final id = file['fileId'] as String;
    final confirmed = await AppConfirmDialog.show(
      context: context,
      title: '删除资料库副本',
      message: '将删除「$name」的副本、解析结果和阅读位置。',
      confirmText: '删除',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await _run(() async {
      await widget.library.delete(id, name);
    });
    if (mounted && _failure == null) {
      await _load(first: true);
    }
  }

  Future<void> _showFileActions(Map<String, Object?> file) async {
    final choice = await showAdaptiveSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.open_in_new_rounded),
              title: const Text('打开查看'),
              onTap: () => Navigator.of(context).pop('open'),
            ),
            if (file['originalAvailable'] != false)
              ListTile(
                leading: const Icon(Icons.drive_file_rename_outline),
                title: const Text('重命名'),
                onTap: () => Navigator.of(context).pop('rename'),
              ),
            if (file['originalAvailable'] != false)
              ListTile(
                leading: const Icon(Icons.download_outlined),
                title: const Text('下载 / 另存为'),
                onTap: () => Navigator.of(context).pop('export'),
              ),
            if (widget.onReferenceFile != null)
              ListTile(
                leading: const Icon(Icons.attach_file_rounded),
                title: const Text('引用到对话'),
                onTap: () => Navigator.of(context).pop('reference'),
              ),
            ListTile(
              leading: Icon(
                Icons.delete_outline_rounded,
                color: context.appColors.error,
              ),
              title: Text(
                '删除资料',
                style: TextStyle(color: context.appColors.error),
              ),
              onTap: () => Navigator.of(context).pop('delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'open':
        await _open(file);
      case 'rename':
        await _rename(file);
      case 'export':
        await _export(file);
      case 'reference':
        widget.onReferenceFile?.call(file);
      case 'delete':
        await _confirmDelete(file);
    }
  }

  Future<void> _rename(Map<String, Object?> file) async {
    final id = file['fileId'] as String?;
    final currentName = file['name'] as String? ?? '';
    if (id == null) return;
    final nextName = await showAppTextInputDialog(
      context: context,
      title: '重命名资料',
      label: '文件名',
      initialValue: currentName,
      confirmText: '保存',
      fieldKey: const Key('library-rename-input'),
      confirmKey: const Key('library-rename-confirm'),
    );
    if (!mounted || nextName == null) return;
    final trimmed = nextName.trim();
    if (trimmed.isEmpty || trimmed == currentName) return;
    await _run(() async {
      await widget.library.renameFile(id, trimmed);
    });
    if (mounted && _failure == null) {
      await _load(first: true);
    }
  }

  String _fileSubtitle(Map<String, Object?> file) {
    final kind = file['kind'] as String?;
    final ext = file['extension'] as String?;
    final parts = <String>[
      planningFileKindLabel(kind, extension: ext),
      if (file['bytes'] is int) formatPlanningBytes(file['bytes'] as int),
    ];
    if (file['pages'] != null && kind == 'pdf') {
      parts.add(
        '第 ${(file['position'] as int? ?? 0) + 1} / ${file['pages']} 页',
      );
    } else if (kind != 'pdf' && kind != 'image' && kind != 'binary') {
      if (file['lines'] is int) parts.add('${file['lines']} 行');
      if (file['characters'] is int &&
          (file['characters'] as int) >= 1000 &&
          !isPlanningCodeExtension(ext)) {
        parts.add(formatPlanningCharCount(file['characters'] as int));
      }
    }
    if (file['originalAvailable'] == false) {
      parts.add('原件缺失（可重新关联）');
    }
    return parts.join(' · ');
  }

  Widget _buildSearchField() => AppSearchField(
    fieldKey: const Key('library-search-input'),
    controller: _search,
    dense: false,
    hintText: '搜索文件名或格式',
    onChanged: _onSearchChanged,
    onSubmitted: (value) {
      _searchDebounce?.cancel();
      _query = value.trim();
      unawaited(_load(first: true));
    },
    onClear: () {
      _search.clear();
      _query = '';
      setState(() {});
      unawaited(_load(first: true));
    },
  );

  Widget _buildHeader() {
    if (!widget.embedded) return _buildSearchField();
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 560;
        final heading = Text(
          '资料空间',
          style: Theme.of(
            context,
          ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
        );
        if (wide) {
          return Row(
            children: [
              heading,
              const Spacer(),
              SizedBox(width: 280, child: _buildSearchField()),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            heading,
            const SizedBox(height: AppMetrics.spaceSm),
            _buildSearchField(),
          ],
        );
      },
    );
  }

  Widget _buildCategoryBar() {
    final appColors = context.appColors;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final category in _LibraryCategory.values) ...[
            Padding(
              padding: const EdgeInsets.only(right: AppMetrics.spaceXs),
              child: ChoiceChip(
                key: Key('library-filter-${category.name}'),
                label: Text(category.label),
                selected: _category == category,
                showCheckmark: false,
                selectedColor: appColors.primarySoft,
                backgroundColor: Colors.transparent,
                side: BorderSide(
                  color: _category == category
                      ? appColors.primary.withValues(alpha: .35)
                      : appColors.hairline,
                ),
                labelStyle: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: _category == category
                      ? appColors.primary
                      : appColors.textSecondary,
                  fontWeight: _category == category
                      ? FontWeight.w600
                      : FontWeight.w500,
                ),
                shape: const StadiumBorder(),
                onSelected: (_) {
                  if (_category == category) return;
                  setState(() => _category = category);
                  unawaited(_load(first: true));
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSummaryAndSortRow() {
    final appColors = context.appColors;
    const sortLabels = {
      'updated_desc': '最近更新',
      'name_asc': '名称',
      'size_desc': '大小',
    };
    return Row(
      children: [
        Expanded(
          child: Text(
            '共 $_totalCount 份${_totalBytes > 0 ? ' · ${formatPlanningBytes(_totalBytes)}' : ''}',
            key: const Key('library-storage-summary'),
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: appColors.textSecondary),
          ),
        ),
        PopupMenuButton<String>(
          key: const Key('library-sort-menu'),
          tooltip: '排序方式',
          initialValue: _sort,
          onSelected: (value) {
            if (_sort == value) return;
            setState(() => _sort = value);
            unawaited(_load(first: true));
          },
          itemBuilder: (_) => [
            for (final entry in sortLabels.entries)
              PopupMenuItem<String>(
                key: Key('library-sort-${entry.key}'),
                value: entry.key,
                child: Text(entry.value),
              ),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppMetrics.spaceSm,
              vertical: AppMetrics.spaceXs,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.sort_rounded,
                  size: AppMetrics.iconSm,
                  color: appColors.textSecondary,
                ),
                const SizedBox(width: AppMetrics.spaceXs),
                Text(
                  sortLabels[_sort] ?? '最近更新',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: appColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFileCard(Map<String, Object?> file, AppColors appColors) {
    final missing = file['originalAvailable'] == false;
    final fileId = file['fileId'] as String?;
    final selected =
        _selecting && fileId != null && _selectedIds.contains(fileId);
    final iconColor = missing ? appColors.error : appColors.primary;
    final badgeColor = missing ? appColors.errorSoft : appColors.surfaceMuted;
    return Card(
      key: fileId == null ? null : Key('library-file-card-$fileId'),
      margin: EdgeInsets.zero,
      elevation: 0,
      color: selected ? appColors.primarySoft : appColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        side: BorderSide(
          color: selected ? appColors.primary : appColors.hairline,
          width: selected ? 1.5 : 1,
        ),
      ),
      child: ListTile(
        leading: _selecting
            ? Icon(
                selected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: AppMetrics.iconMd,
                color: selected ? appColors.primary : appColors.textSecondary,
              )
            : SizedBox(
                width: 36,
                height: 36,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: badgeColor,
                    borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
                  ),
                  child: Icon(
                    missing
                        ? Icons.link_off_outlined
                        : _kindIcon(file['kind'] as String?),
                    size: AppMetrics.iconSm,
                    color: iconColor,
                  ),
                ),
              ),
        title: Text(
          file['name'] as String,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          _fileSubtitle(file),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: appColors.textSecondary),
        ),
        trailing: _selecting
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!missing)
                    IconButton(
                      key: Key('library-export-${file['fileId']}'),
                      tooltip: '下载 / 另存为',
                      icon: const Icon(Icons.download_outlined),
                      onPressed: _busy ? null : () => _export(file),
                    ),
                  if (_canReference)
                    IconButton(
                      tooltip: '引用到对话',
                      icon: const Icon(Icons.attach_file_rounded),
                      onPressed: _busy
                          ? null
                          : () {
                              if (widget.onReferenceFiles != null) {
                                widget.onReferenceFiles!([file]);
                              } else {
                                widget.onReferenceFile?.call(file);
                              }
                            },
                    ),
                  IconButton(
                    tooltip: '更多操作',
                    icon: const Icon(Icons.more_horiz_rounded),
                    onPressed: _busy ? null : () => _showFileActions(file),
                  ),
                ],
              ),
        onTap: _busy
            ? null
            : _selecting
            ? () => _toggleSelection(file)
            : () => _open(file),
        onLongPress: _busy ? null : () => _enterSelectionWith(file),
      ),
    );
  }

  Widget _buildFileList(
    List<Map<String, Object?>> visible,
    AppColors appColors,
  ) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = constraints.maxWidth >= 1280
          ? 3
          : constraints.maxWidth >= 800
          ? 2
          : 1;
      if (columns > 1) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < visible.length; i += columns)
              Padding(
                padding: EdgeInsets.only(
                  bottom: i + columns < visible.length ? AppMetrics.spaceSm : 0,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var col = 0; col < columns; col++) ...[
                      if (col > 0) const SizedBox(width: AppMetrics.spaceSm),
                      Expanded(
                        child: i + col < visible.length
                            ? _buildFileCard(visible[i + col], appColors)
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < visible.length; i++)
            Padding(
              padding: EdgeInsets.only(
                bottom: i + 1 < visible.length ? AppMetrics.spaceSm : 0,
              ),
              child: _buildFileCard(visible[i], appColors),
            ),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final visible = _visibleFiles;
    final appColors = context.appColors;
    return DesktopDropOverlay(
      allowShiftPasteAsText: false,
      attachLabel: '松手批量存入资料空间',
      onDropFiles: (paths, {required pasteAsText}) =>
          unawaited(_importPaths(paths)),
      child: _LibraryBody(
        children: [
          _buildHeader(),
          _buildCategoryBar(),
          _buildSummaryAndSortRow(),
          if (_selecting)
            DecoratedBox(
              key: const Key('library-batch-bar'),
              decoration: BoxDecoration(
                color: appColors.card,
                borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
                border: Border.all(
                  color: appColors.primary.withValues(alpha: 0.35),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppMetrics.spaceMd,
                  vertical: AppMetrics.spaceSm,
                ),
                child: Wrap(
                  spacing: AppMetrics.spaceSm,
                  runSpacing: AppMetrics.spaceXs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    Wrap(
                      spacing: AppMetrics.spaceSm,
                      runSpacing: AppMetrics.spaceXs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '已选 ${_selectedIds.length} 个文件',
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        TextButton(
                          key: const Key('library-batch-select-all'),
                          onPressed: _busy || visible.isEmpty
                              ? null
                              : () => _toggleSelectAllVisible(visible),
                          child: Text(
                            visible.isNotEmpty &&
                                    visible.every(
                                      (f) => _selectedIds.contains(
                                        f['fileId'] as String?,
                                      ),
                                    )
                                ? '取消全选'
                                : '全选当前',
                          ),
                        ),
                        TextButton(
                          key: const Key('library-batch-cancel'),
                          onPressed: _busy ? null : _exitSelection,
                          child: const Text('退出多选'),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: AppMetrics.spaceSm,
                      runSpacing: AppMetrics.spaceXs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (_canReference)
                          FilledButton.icon(
                            key: const Key('library-batch-reference'),
                            onPressed: _busy || _selectedIds.isEmpty
                                ? null
                                : _referenceSelectedFiles,
                            icon: const Icon(
                              Icons.attach_file_rounded,
                              size: AppMetrics.iconSm,
                            ),
                            label: Text('引用到对话 (${_selectedIds.length})'),
                          ),
                        OutlinedButton.icon(
                          key: const Key('library-batch-delete'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: appColors.error,
                            side: BorderSide(
                              color: appColors.error.withValues(alpha: 0.45),
                            ),
                          ),
                          onPressed: _busy || _selectedIds.isEmpty
                              ? null
                              : _confirmBatchDelete,
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: AppMetrics.iconSm,
                          ),
                          label: Text('删除 (${_selectedIds.length})'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            )
          else
            Wrap(
              spacing: AppMetrics.spaceSm,
              runSpacing: AppMetrics.spaceXs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  key: const Key('library-import-button'),
                  onPressed: _busy ? null : _import,
                  icon: const Icon(Icons.file_open_outlined),
                  label: const Text('导入文件'),
                ),
                OutlinedButton.icon(
                  key: const Key('library-new-note-button'),
                  onPressed: _busy ? null : _createNote,
                  icon: const Icon(Icons.note_add_outlined),
                  label: const Text('新建笔记'),
                ),
                if (visible.isNotEmpty)
                  OutlinedButton.icon(
                    key: const Key('library-multi-select-button'),
                    onPressed: _busy
                        ? null
                        : () => setState(() => _selecting = true),
                    icon: const Icon(Icons.checklist_rounded),
                    label: const Text('多选'),
                  ),
                if (PlatformPortsScope.maybeOf(
                      context,
                    )?.desktopInput.supported ??
                    false)
                  Text(
                    '支持拖入任意格式文件 · 长按卡片可多选引用',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: appColors.textSecondary,
                    ),
                  ),
              ],
            ),
          if (_busy) const LinearProgressIndicator(),
          if (_failure != null) Text(_failure!),
          if (_failure != null && !_busy)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => _load(first: true),
                child: const Text('重试读取'),
              ),
            ),
          if (visible.isEmpty && !_busy && _failure == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppMetrics.spaceXl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.folder_copy_outlined,
                    size: AppMetrics.iconXl,
                    color: appColors.textSecondary,
                  ),
                  const SizedBox(height: AppMetrics.spaceSm),
                  Text(
                    _query.isNotEmpty
                        ? '没有找到匹配的资料'
                        : _category != _LibraryCategory.all
                        ? '当前分类暂无文件'
                        : '资料空间还是空的',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: AppMetrics.spaceXs),
                  Text(
                    '支持存储任意格式文件：文档、表格、演示、文本/代码、图像、压缩包、音视频及其他二进制文件。',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: appColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          if (visible.isNotEmpty) _buildFileList(visible, appColors),
          if (_next != null && !_busy && _files.isNotEmpty)
            Align(
              alignment: Alignment.center,
              child: TextButton(onPressed: _load, child: const Text('加载更多')),
            ),
        ],
      ),
    );
  }
}

class PlanningLibraryReaderPage extends StatefulWidget {
  const PlanningLibraryReaderPage({
    super.key,
    required this.library,
    required this.id,
    required this.title,
    this.initialPage,
    this.initialLine,
    this.onInspectPage,
  });
  final PlanningLibrary library;
  final String id;
  final String title;
  final int? initialPage;
  final int? initialLine;
  final PlanningVision? onInspectPage;

  @override
  State<PlanningLibraryReaderPage> createState() =>
      _PlanningLibraryReaderPageState();
}

class _PlanningLibraryReaderPageState extends State<PlanningLibraryReaderPage> {
  static const _readerChunkChars = 60000;

  Map<String, Object?>? _info, _part;
  String? _message;
  String _continuousText = '';
  int _loadedStartLine = 1;
  int _loadedEndLine = 0;
  int? _nextStartLine;
  int? _nextStartChar;
  bool _hasMoreText = false;
  List<Map<String, Object?>>? _matches;
  int? _searchTotal;
  int? _searchNextOffset;
  String? _searchMatchMode;
  String? _activeSearchQuery;
  int _position = 0;
  int _checked = 0;
  int? _batchTotal;
  PlanningOcrStatus? _ocr;
  final _failed = <int>[];
  CancellationToken? _running;
  Uint8List? _preview;
  final _query = TextEditingController();
  bool _editingText = false;
  TextEditingController? _editController;

  PlanningLibrary get _library => widget.library;
  String get _id => widget.id;
  int? get _pages => _info?['pages'] as int?;
  bool get _isPaged => _pages != null;
  bool get _isCode => isPlanningCodeFile(
    _info?['kind'] as String?,
    _info?['extension'] as String?,
    widget.title,
  );

  @override
  void initState() {
    super.initState();
    _work((token) async {
      // 打开阅读器时先确保文本统计/提取可用，拿到最新的行数、字数与大纲。
      _info = await _library.describe(_id, ensureIndex: true, token: token);
      _position = _info!['position'] as int? ?? 0;
      final kind = _info!['kind'] as String?;
      if (kind == 'pdf' || kind == 'image') {
        unawaited(
          _library
              .ocrStatus()
              .then((status) {
                if (mounted) setState(() => _ocr = status);
              })
              .catchError((Object _) {}),
        );
      }
      if (_info!['originalAvailable'] == true ||
          _info!['characters'] != null ||
          _info!['parts'] != null ||
          (_info!['processedPages'] as Map).isNotEmpty) {
        if (_isPaged) {
          final totalPages = _pages ?? 1;
          final targetPage = widget.initialPage != null && totalPages > 0
              ? (widget.initialPage! - 1).clamp(0, totalPages - 1)
              : _position;
          await _loadPage(targetPage);
          if (kind == 'image' && _info!['originalAvailable'] == true) {
            try {
              _preview = await _library.previewPage(_id, _position + 1);
            } catch (_) {}
          }
        } else if (kind != 'binary') {
          final targetLine =
              widget.initialLine != null && widget.initialLine! >= 1
              ? widget.initialLine!
              : 1;
          await _loadText(startLine: targetLine);
        }
      }
    });
  }

  @override
  void dispose() {
    _running?.cancel();
    _query.dispose();
    _editController?.dispose();
    super.dispose();
  }

  Future<void> _jumpToTarget() async {
    final isPaged = _isPaged;
    final raw = await showAppTextInputDialog(
      context: context,
      title: isPaged ? '跳转页码' : '跳转行号',
      label: isPaged ? '页码（1–${_pages ?? 1}）' : '行号（>= 1）',
      initialValue: isPaged ? '${_position + 1}' : '$_loadedStartLine',
      keyboardType: TextInputType.number,
      confirmText: '跳转',
      fieldKey: const Key('library-reader-jump-input'),
      confirmKey: const Key('library-reader-jump-confirm'),
    );
    if (!mounted || raw == null) return;
    final target = int.tryParse(raw.trim());
    if (target == null || target < 1) {
      setState(() => _message = isPaged ? '请输入有效页码' : '请输入有效行号');
      return;
    }
    if (isPaged) {
      final total = _pages ?? 1;
      final clamped = total > 0 ? (target - 1).clamp(0, total - 1) : 0;
      await _work((_) => _loadPage(clamped));
    } else {
      await _work((_) => _loadText(startLine: target));
    }
  }

  Future<void> _beginEdit() async {
    await _work((_) async {
      final bytes = await _library.readOriginalBytes(_id);
      final initial = bytes != null
          ? utf8.decode(bytes, allowMalformed: true)
          : _continuousText;
      _editController?.dispose();
      _editController = TextEditingController(text: initial);
      _editingText = true;
    });
  }

  Future<void> _saveEdit() async {
    final controller = _editController;
    if (controller == null) return;
    final content = controller.text;
    await _work((token) async {
      await _library.replaceTextFile(_id, content: content);
      _info = await _library.describe(_id, ensureIndex: true, token: token);
      _editingText = false;
      controller.dispose();
      _editController = null;
      await _loadText(startLine: _loadedStartLine < 1 ? 1 : _loadedStartLine);
    });
  }

  void _cancelEdit() {
    _editController?.dispose();
    _editController = null;
    setState(() => _editingText = false);
  }

  Future<void> _work(Future<void> Function(CancellationToken) action) async {
    if (_running != null) return;
    final token = CancellationToken();
    setState(() {
      _running = token;
      _message = null;
    });
    try {
      await action(token);
    } catch (error) {
      if (!token.isCancelled) {
        _message = userErrorMessage(error, fallback: '资料处理失败，请检查原件并重试');
      }
    } finally {
      if (mounted) {
        setState(() {
          if (token.isCancelled) _message = '已停止，已完成的结果可继续使用';
          _running = null;
          _batchTotal = null;
        });
      }
    }
  }

  Future<void> _loadPage(int position, {String? query}) async {
    final part = await _library.read(_id, position, query, token: _running);
    if (part['found'] == false) {
      _message = part['message'] as String? ?? '没有找到匹配的文字';
      return;
    }
    _clearSearch();
    _part = part;
    _preview = null;
    if (part['kind'] == 'binary' || part['readableLocally'] == false) {
      return;
    }
    final actual = (part['page'] as int? ?? position + 1) - 1;
    _position = part['offset'] as int? ?? actual;
    await _library.mark(_id, _position);
    _info = await _library.describe(_id);
  }

  Future<void> _loadText({
    int? startChar,
    int? startLine,
    int offset = 0,
    bool append = false,
  }) async {
    final part = await _library.read(
      _id,
      offset,
      null,
      startLine: startLine,
      startChar: startChar,
      maxChars: _readerChunkChars,
      token: _running,
    );
    if (part['found'] == false) {
      _message = part['message'] as String? ?? '没有找到可读文字';
      return;
    }
    _clearSearch();
    _part = part;
    _preview = null;
    if (part['kind'] == 'binary' || part['readableLocally'] == false) {
      return;
    }
    final chunk = part['text'] as String? ?? '';
    final isLegacy = part['legacy'] == true;
    if (isLegacy) {
      _continuousText = chunk;
      _hasMoreText = part['nextOffset'] is int;
      _nextStartLine = null;
      _position = part['offset'] as int? ?? offset;
      return;
    }
    final chunkStartLine = part['startLine'] as int? ?? startLine ?? 1;
    final chunkEndLine = part['endLine'] as int? ?? chunkStartLine;
    if (append && _continuousText.isNotEmpty) {
      _continuousText = startChar == null
          ? '$_continuousText\n$chunk'
          : '$_continuousText$chunk';
      _loadedEndLine = chunkEndLine;
    } else {
      _continuousText = chunk;
      _loadedStartLine = chunkStartLine;
      _loadedEndLine = chunkEndLine;
    }
    _hasMoreText = part['hasMore'] == true;
    _nextStartLine = part['nextStartLine'] as int?;
    _nextStartChar = _nextStartLine == null
        ? part['nextStartChar'] as int?
        : null;
    _position = _loadedStartLine > 0 ? _loadedStartLine - 1 : 0;
  }

  Future<void> _runSearch(
    String query, {
    int offset = 0,
    bool append = false,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      _clearSearch();
      return;
    }
    final part = await _library.read(
      _id,
      offset,
      trimmed,
      limit: 15,
      token: _running,
    );
    if (part['matches'] is List) {
      if (part['found'] == false) {
        if (!append) _clearSearch();
        _message = part['message'] as String? ?? '没有找到匹配的文字';
        return;
      }
      final incoming = [
        for (final match in (part['matches'] as List))
          if (match is Map) match.cast<String, Object?>(),
      ];
      _activeSearchQuery = trimmed;
      _matches = append && _matches != null
          ? [..._matches!, ...incoming]
          : incoming;
      _searchTotal = part['totalMatches'] as int?;
      _searchNextOffset = part['nextOffset'] as int?;
      _searchMatchMode = part['matchMode'] as String?;
      _message = null;
      return;
    }
    if (part['found'] == false) {
      _message = part['message'] as String? ?? '没有找到匹配的文字';
      return;
    }
    _clearSearch();
    _part = part;
    _continuousText = part['text'] as String? ?? '';
    _position = part['offset'] as int? ?? 0;
  }

  void _clearSearch() {
    _matches = null;
    _searchTotal = null;
    _searchNextOffset = null;
    _searchMatchMode = null;
    _activeSearchQuery = null;
  }

  VoidCallback? _outlineTap(Map<String, Object?> entry, bool idle) {
    if (!idle) return null;
    final pageNumber = entry['page'];
    if (pageNumber is int) {
      return () => _work((_) => _loadPage(pageNumber - 1));
    }
    final line = entry['line'];
    if (line is int && !_isPaged) {
      return () => _work((_) => _loadText(startLine: line));
    }
    final offset = entry['offset'];
    if (offset is int) {
      return () => _work(
        (_) => _isPaged ? _loadPage(offset) : _loadText(offset: offset),
      );
    }
    return null;
  }

  Future<void> _processBook(
    CancellationToken token, {
    required bool onlyFailed,
  }) async {
    setState(() {
      _checked = 0;
      _batchTotal = null;
      _failed.clear();
    });
    final summary = await _library.processBook(
      _id,
      PlanningPageMethod.automatic,
      token,
      onlyFailed: onlyFailed,
      onProgress: (done, total, _) {
        if (mounted) {
          setState(() {
            _checked = done;
            _batchTotal = total;
          });
        }
      },
    );
    _info = await _library.describe(_id);
    final failedList = (summary['failedPages'] as List? ?? const [])
        .whereType<int>()
        .toList();
    _failed
      ..clear()
      ..addAll(failedList);
    final checkedCount = summary['checked'] as int? ?? 0;
    _message = checkedCount == 0
        ? (onlyFailed ? '没有需要重试的失败页' : '所有页面均已处理，无需重复解析')
        : failedList.isEmpty
        ? '已处理 $checkedCount 页（失败 0 页）'
        : '已处理 $checkedCount 页，待重试页码：${failedList.join('、')}';
  }

  Future<void> _delete() async {
    final confirmed = await AppConfirmDialog.show(
      context: context,
      title: '删除资料库副本',
      message: '将删除「${widget.title}」的副本、解析结果和阅读位置。',
      confirmText: '删除',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await _work((_) async {
      await _library.delete(_id, widget.title);
      if (mounted) Navigator.pop(context);
    });
  }

  Widget _buildCountPill(int count, AppColors appColors) => DecoratedBox(
    decoration: BoxDecoration(
      color: appColors.primarySoft,
      borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceSm,
        vertical: 2,
      ),
      child: Text(
        '$count',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: appColors.primary,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );

  Widget _buildLocationPill(String label, AppColors appColors) => DecoratedBox(
    decoration: BoxDecoration(
      color: appColors.surfaceMuted,
      borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceSm,
        vertical: 2,
      ),
      child: Text(
        label,
        style: Theme.of(
          context,
        ).textTheme.labelSmall?.copyWith(color: appColors.textSecondary),
      ),
    ),
  );

  Widget _buildOutlineRow(
    Map<String, Object?> entry,
    bool idle,
    AppColors appColors,
  ) {
    final depth = (entry['depth'] as int? ?? 0).clamp(0, 4);
    final barWidth = depth == 0 ? 3.0 : 2.0;
    final barHeight = depth == 0 ? 16.0 : (depth == 1 ? 14.0 : 12.0);
    final barColor = depth == 0
        ? appColors.primary
        : (depth == 1 ? appColors.textSecondary : appColors.hairline);
    final titleColor = depth <= 1
        ? appColors.textPrimary
        : appColors.textSecondary;
    final fontWeight = depth == 0
        ? FontWeight.w600
        : (depth == 1 ? FontWeight.w500 : FontWeight.w400);
    final baseStyle = _isCode
        ? Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(fontFamily: 'monospace')
        : Theme.of(context).textTheme.bodyMedium;
    final location = entry['page'] is int
        ? '第 ${entry['page']} 页'
        : entry['line'] is int
        ? '第 ${entry['line']} 行'
        : null;
    final onTap = _outlineTap(entry, idle);
    return InkWell(
      borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppMetrics.spaceMd + depth * 14.0,
          AppMetrics.spaceXs + 2,
          AppMetrics.spaceMd,
          AppMetrics.spaceXs + 2,
        ),
        child: Row(
          children: [
            Container(
              width: barWidth,
              height: barHeight,
              decoration: BoxDecoration(
                color: barColor,
                borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
              ),
            ),
            const SizedBox(width: AppMetrics.spaceSm),
            Expanded(
              child: Text(
                '${entry['title'] ?? ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: baseStyle?.copyWith(
                  color: titleColor,
                  fontWeight: fontWeight,
                ),
              ),
            ),
            if (location != null) ...[
              const SizedBox(width: AppMetrics.spaceSm),
              _buildLocationPill(location, appColors),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildOutlineCard(
    List<Map<String, Object?>> outlineList,
    bool idle,
    AppColors appColors, {
    required bool alwaysExpanded,
  }) {
    final title = _isCode ? '符号大纲' : '目录';
    final icon = _isCode
        ? Icons.account_tree_outlined
        : Icons.format_list_bulleted_rounded;
    final titleRow = Row(
      children: [
        Text(
          title,
          style: Theme.of(
            context,
          ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(width: AppMetrics.spaceSm),
        _buildCountPill(outlineList.length, appColors),
      ],
    );
    final entries = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final entry in outlineList)
          _buildOutlineRow(entry, idle, appColors),
      ],
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: appColors.card,
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        border: Border.all(color: appColors.hairline),
      ),
      child: alwaysExpanded
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppMetrics.spaceMd,
                    vertical: AppMetrics.spaceSm + 2,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        icon,
                        size: AppMetrics.iconSm,
                        color: appColors.primary,
                      ),
                      const SizedBox(width: AppMetrics.spaceSm),
                      Expanded(child: titleRow),
                    ],
                  ),
                ),
                Divider(height: 1, color: appColors.hairline),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: AppMetrics.spaceXs,
                  ),
                  child: entries,
                ),
              ],
            )
          : AppExpansionTile(
              insetHeader: false,
              leading: Icon(
                icon,
                size: AppMetrics.iconSm,
                color: appColors.primary,
              ),
              title: titleRow,
              childrenPadding: const EdgeInsets.only(
                bottom: AppMetrics.spaceXs,
              ),
              children: [entries],
            ),
    );
  }

  Widget _buildBookmarksCard(
    List<Map<String, Object?>> bookmarks,
    bool idle,
    AppColors appColors, {
    required bool alwaysExpanded,
  }) {
    final titleRow = Row(
      children: [
        Text(
          '书签',
          style: Theme.of(
            context,
          ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(width: AppMetrics.spaceSm),
        _buildCountPill(bookmarks.length, appColors),
      ],
    );
    final entries = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final ref in bookmarks)
          InkWell(
            borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
            onTap: idle
                ? () => _work(
                    (_) => _isPaged
                        ? _loadPage(ref['position'] as int)
                        : _loadText(startLine: (ref['position'] as int) + 1),
                  )
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceMd,
                vertical: AppMetrics.spaceSm,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.bookmark_rounded,
                    size: AppMetrics.iconXs,
                    color: appColors.primary,
                  ),
                  const SizedBox(width: AppMetrics.spaceSm),
                  Expanded(
                    child: Text(
                      ref['label'] as String,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: appColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: appColors.card,
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        border: Border.all(color: appColors.hairline),
      ),
      child: alwaysExpanded
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppMetrics.spaceMd,
                    vertical: AppMetrics.spaceSm + 2,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.bookmark_outline_rounded,
                        size: AppMetrics.iconSm,
                        color: appColors.primary,
                      ),
                      const SizedBox(width: AppMetrics.spaceSm),
                      Expanded(child: titleRow),
                    ],
                  ),
                ),
                Divider(height: 1, color: appColors.hairline),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: AppMetrics.spaceXs,
                  ),
                  child: entries,
                ),
              ],
            )
          : AppExpansionTile(
              insetHeader: false,
              leading: Icon(
                Icons.bookmark_outline_rounded,
                size: AppMetrics.iconSm,
                color: appColors.primary,
              ),
              title: titleRow,
              childrenPadding: const EdgeInsets.only(
                bottom: AppMetrics.spaceXs,
              ),
              children: [entries],
            ),
    );
  }

  Future<void> _refreshOcrStatus() async {
    try {
      final status = await _library.ocrStatus();
      if (!mounted) return;
      setState(() => _ocr = status);
      showAppNotice(
        context,
        status.available
            ? '已检测到 ${status.engine}（离线可用）'
            : '暂未检测到可用离线 OCR：${status.note}',
      );
    } catch (_) {}
  }

  Future<void> _openWindowsLanguageSettings() async {
    final uri = Uri.parse('ms-settings:regionlanguage');
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok && mounted) {
        showAppNotice(context, '请手动打开「Windows 设置 → 时间和语言 → 语言和区域」');
      }
    } catch (_) {
      if (mounted) {
        showAppNotice(context, '请手动打开「Windows 设置 → 时间和语言 → 语言和区域」');
      }
    }
  }

  ButtonStyle _uniformButtonStyle({
    Color? foregroundColor,
    Color? backgroundColor,
    BorderSide? side,
  }) => ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(0, 40)),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceMd,
        vertical: AppMetrics.spaceSm,
      ),
    ),
    foregroundColor: foregroundColor == null
        ? null
        : WidgetStatePropertyAll(foregroundColor),
    backgroundColor: backgroundColor == null
        ? null
        : WidgetStatePropertyAll(backgroundColor),
    side: side == null ? null : WidgetStatePropertyAll(side),
  );

  Widget _buildMetaAndOcrSection(
    BuildContext context,
    AppColors appColors, {
    required bool idle,
    required bool original,
    required int page,
    required int? pageCount,
    required int? lines,
    required int? characters,
    required int? bytes,
    required bool outlineTruncated,
    required Map<Object?, Object?> processed,
    required bool asCard,
  }) {
    final items = <Widget>[];
    final isImage = _info?['kind'] == 'image';
    final isWindows = Theme.of(context).platform == TargetPlatform.windows;
    if (pageCount != null) {
      if (_ocr case final ocr?) {
        final ok = ocr.available;
        items.add(
          Container(
            padding: const EdgeInsets.all(AppMetrics.spaceSm + 2),
            decoration: BoxDecoration(
              color: ok
                  ? appColors.surfaceMuted
                  : appColors.warning.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
              border: ok
                  ? null
                  : Border.all(
                      color: appColors.warning.withValues(alpha: 0.35),
                    ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      ok
                          ? Icons.document_scanner_outlined
                          : Icons.warning_amber_rounded,
                      size: AppMetrics.iconSm,
                      color: ok ? appColors.primary : appColors.warning,
                    ),
                    const SizedBox(width: AppMetrics.spaceXs),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${ocr.engine} · ${ocr.offlineReady ? '离线可用' : '待配置'}',
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(
                                  color: ok
                                      ? appColors.textPrimary
                                      : appColors.warning,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            ok ? ocr.sizeHint : ocr.note,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: appColors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (!ok) ...[
                  const SizedBox(height: AppMetrics.spaceSm),
                  Wrap(
                    spacing: AppMetrics.spaceXs,
                    runSpacing: AppMetrics.spaceXs,
                    children: [
                      if (isWindows)
                        OutlinedButton.icon(
                          key: const Key('library-ocr-open-settings'),
                          style: _uniformButtonStyle(),
                          onPressed: _openWindowsLanguageSettings,
                          icon: const Icon(
                            Icons.settings_outlined,
                            size: AppMetrics.iconSm,
                          ),
                          label: const Text('打开语言设置'),
                        ),
                      OutlinedButton.icon(
                        key: const Key('library-ocr-recheck'),
                        style: _uniformButtonStyle(),
                        onPressed: idle ? _refreshOcrStatus : null,
                        icon: const Icon(
                          Icons.refresh_rounded,
                          size: AppMetrics.iconSm,
                        ),
                        label: const Text('重新检测'),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        );
      }
      final textCount = (processed['text'] as List?)?.length ?? 0;
      final ocrCount = (processed['ocr'] as List?)?.length ?? 0;
      final visionCount = (processed['vision'] as List?)?.length ?? 0;
      final readCount = (_info?['readPages'] as List?)?.length ?? 0;
      final failedMap = _info?['failedPages'] as Map? ?? const {};
      final processedUnion = <int>{
        for (final k in ['text', 'ocr', 'vision'])
          for (final p in (processed[k] as List? ?? const []))
            if (p is int) p,
      };
      final unreadCount = (pageCount - processedUnion.length).clamp(
        0,
        pageCount,
      );
      items.add(
        Text(
          isImage
              ? '图像原件${bytes != null ? ' · ${formatPlanningBytes(bytes)}' : ''}'
                    '${ocrCount > 0 ? ' · 已 OCR 识别' : ''}'
              : '共 $pageCount 页 · 已阅读 $readCount 页 · 未处理 $unreadCount 页\n'
                    '文字层 $textCount 页 · OCR $ocrCount 页 · 视觉 $visionCount 页'
                    '${failedMap.isEmpty ? '' : ' · 失败 ${failedMap.length} 页'}',
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: appColors.textSecondary),
        ),
      );
      if (isImage) {
        items.add(
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              style: _uniformButtonStyle(),
              onPressed: idle && original
                  ? () => _work((token) async {
                      _part = await _library.processPage(
                        _id,
                        page,
                        PlanningPageMethod.ocr,
                        token,
                      );
                      _info = await _library.describe(_id);
                    })
                  : null,
              icon: const Icon(
                Icons.document_scanner_outlined,
                size: AppMetrics.iconSm,
              ),
              label: const Text('本机 OCR 提取文字'),
            ),
          ),
        );
      } else {
        items.add(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: _uniformButtonStyle(),
                  onPressed: idle && original
                      ? () => _work(
                          (token) => _processBook(token, onlyFailed: false),
                        )
                      : null,
                  icon: const Icon(
                    Icons.auto_stories_outlined,
                    size: AppMetrics.iconSm,
                  ),
                  label: const Text('解析全书 · 自动续传'),
                ),
              ),
              const SizedBox(height: AppMetrics.spaceXs),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: _uniformButtonStyle(),
                      onPressed: idle && original
                          ? () => _work((token) async {
                              _part = await _library.processPage(
                                _id,
                                page,
                                PlanningPageMethod.ocr,
                                token,
                              );
                              _info = await _library.describe(_id);
                            })
                          : null,
                      icon: const Icon(
                        Icons.document_scanner_outlined,
                        size: AppMetrics.iconSm,
                      ),
                      label: const Text('本机 OCR'),
                    ),
                  ),
                  const SizedBox(width: AppMetrics.spaceXs),
                  Expanded(
                    child: OutlinedButton.icon(
                      style: _uniformButtonStyle(),
                      onPressed: idle && original
                          ? () => _work((_) async {
                              _preview = _preview == null
                                  ? await _library.previewPage(_id, page)
                                  : null;
                            })
                          : null,
                      icon: Icon(
                        _preview == null
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        size: AppMetrics.iconSm,
                      ),
                      label: Text(_preview == null ? '查看原页' : '收起原页'),
                    ),
                  ),
                ],
              ),
              if (_failed.isNotEmpty || failedMap.isNotEmpty) ...[
                const SizedBox(height: AppMetrics.spaceXs),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: _uniformButtonStyle(
                      foregroundColor: appColors.warning,
                      side: BorderSide(
                        color: appColors.warning.withValues(alpha: 0.45),
                      ),
                    ),
                    onPressed: idle && original
                        ? () => _work(
                            (token) => _processBook(token, onlyFailed: true),
                          )
                        : null,
                    icon: const Icon(
                      Icons.refresh_rounded,
                      size: AppMetrics.iconSm,
                    ),
                    label: const Text('重试失败页'),
                  ),
                ),
              ],
            ],
          ),
        );
      }
    } else if (lines != null || characters != null || bytes != null) {
      final summary = [
        if (lines != null) '共 $lines 行',
        if (characters != null) formatPlanningCharCount(characters),
        if (bytes != null) formatPlanningBytes(bytes),
        if (outlineTruncated) '大纲已截断',
      ].join(' · ');
      items.add(
        Text(
          summary,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: appColors.textSecondary),
        ),
      );
    }
    if (items.isEmpty) return const SizedBox.shrink();
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(height: AppMetrics.spaceSm),
          items[i],
        ],
      ],
    );
    if (!asCard) return content;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: appColors.card,
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        border: Border.all(color: appColors.hairline),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppMetrics.spaceMd),
        child: content,
      ),
    );
  }

  Widget _buildActionBar(
    BuildContext context,
    AppColors appColors, {
    required bool idle,
    required int? pageCount,
    required int page,
  }) => Wrap(
    spacing: AppMetrics.spaceSm,
    runSpacing: AppMetrics.spaceXs,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      FilledButton.icon(
        style: _uniformButtonStyle(),
        onPressed: idle
            ? () => Navigator.pop(context, {..._info!, 'position': _position})
            : null,
        icon: const Icon(Icons.attach_file_rounded, size: AppMetrics.iconSm),
        label: const Text('引用到会话'),
      ),
      if (_part != null)
        OutlinedButton.icon(
          style: _uniformButtonStyle(),
          onPressed: idle
              ? () => _work((_) async {
                  await _library.mark(
                    _id,
                    _position,
                    label: pageCount == null
                        ? '第 $_loadedStartLine 行'
                        : '第 $page 页',
                  );
                  _info = await _library.describe(_id);
                })
              : null,
          icon: const Icon(
            Icons.bookmark_add_outlined,
            size: AppMetrics.iconSm,
          ),
          label: const Text('添加书签'),
        ),
      OutlinedButton.icon(
        key: const Key('library-reader-delete'),
        style: _uniformButtonStyle(
          foregroundColor: appColors.error,
          side: BorderSide(color: appColors.error.withValues(alpha: 0.45)),
        ),
        onPressed: idle ? _delete : null,
        icon: const Icon(Icons.delete_outline_rounded, size: AppMetrics.iconSm),
        label: const Text('删除资料'),
      ),
      if (!idle)
        OutlinedButton.icon(
          style: _uniformButtonStyle(),
          onPressed: () => _running?.cancel(),
          icon: const Icon(Icons.stop_circle_outlined, size: AppMetrics.iconSm),
          label: const Text('停止处理'),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final appColors = context.appColors;
    final idle = _running == null;
    final original = _info?['originalAvailable'] == true;
    final page = _position + 1;
    final outlineList = (_info?['outline'] as List? ?? const [])
        .whereType<Map<String, Object?>>()
        .toList();
    final bookmarks = (_info?['references'] as List? ?? const [])
        .whereType<Map<String, Object?>>()
        .where((ref) => ref['label'] != null)
        .toList();
    final processed = _info?['processedPages'] as Map? ?? const {};
    final pageCount = _pages;
    final characters = _info?['characters'] as int?;
    final lines = _info?['lines'] as int?;
    final bytes = _info?['bytes'] as int?;
    final outlineTruncated = _info?['outlineTruncated'] == true;
    final isLegacy = _part?['legacy'] == true;
    final matches = _matches;
    final searchTotal = _searchTotal;
    final pagedText = _part?['text'] as String?;

    final statusChildren = <Widget>[
      if (_info != null && !original)
        Text(
          '原件缺失 · 已缓存的内容仍可浏览，请重新关联同版本文件后下载或更新',
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: appColors.warning),
        ),
      if (!original && _info != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: idle
                ? () => _work((token) async {
                    if (await _library.relink(_id)) {
                      _info = await _library.describe(
                        _id,
                        ensureIndex: true,
                        token: token,
                      );
                      _position = _info!['position'] as int? ?? 0;
                      if (_isPaged) {
                        await _loadPage(_position);
                      } else if (_info!['kind'] != 'binary') {
                        await _loadText(startLine: 1);
                      }
                    }
                  })
                : null,
            child: const Text('重新关联原件'),
          ),
        ),
      if (!idle)
        LinearProgressIndicator(
          value: _batchTotal == null ? null : _checked / _batchTotal!,
        ),
      if (_batchTotal != null) Text('已检查 $_checked / $_batchTotal 页'),
      if (_message != null) Text(_message!),
      if (_info != null)
        _buildActionBar(
          context,
          appColors,
          idle: idle,
          pageCount: pageCount,
          page: page,
        ),
    ];

    final mainContentChildren = <Widget>[
      if (_info != null && _info!['kind'] == 'binary')
        Card(
          margin: EdgeInsets.zero,
          elevation: 0,
          color: appColors.card,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
            side: BorderSide(color: appColors.hairline),
          ),
          child: ListTile(
            leading: Icon(
              Icons.insert_drive_file_outlined,
              color: appColors.primary,
            ),
            title: Text(
              '${planningFileKindLabel('binary')} · '
              '${(_info!['extension'] as String? ?? '').isEmpty ? '无扩展名' : '.${_info!['extension']}'}',
            ),
            subtitle: Text(
              '大小：${bytes != null ? formatPlanningBytes(bytes) : '未知'}\n'
              '原件已安全保存在个人资料库工作空间。点击「引用到会话」后，可让规划助手委派开发模式解析或转换此文件。',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: appColors.textSecondary),
            ),
          ),
        ),
      if (_info != null && _info!['kind'] != 'binary') ...[
        if (_info!['kind'] != 'image')
          AppSearchField(
            controller: _query,
            enabled: idle,
            dense: false,
            hintText: pageCount == null ? '查找正文（空格分隔多个关键词）' : '检索已处理页',
            onChanged: (_) => setState(() {}),
            onSubmitted: (text) => _work(
              (_) => _isPaged ? _loadPage(0, query: text) : _runSearch(text),
            ),
            trailingAction: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_query.text.isNotEmpty)
                  IconButton(
                    tooltip: '清空',
                    icon: const Icon(
                      Icons.close_rounded,
                      size: AppMetrics.iconSm,
                    ),
                    onPressed: idle
                        ? () {
                            _query.clear();
                            setState(_clearSearch);
                          }
                        : null,
                  ),
                IconButton(
                  tooltip: '查找',
                  icon: const Icon(
                    Icons.arrow_forward_rounded,
                    size: AppMetrics.iconSm,
                  ),
                  onPressed: idle
                      ? () => _work(
                          (_) => _isPaged
                              ? _loadPage(0, query: _query.text)
                              : _runSearch(_query.text),
                        )
                      : null,
                ),
              ],
            ),
          ),
        if (matches != null) ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  '找到 ${searchTotal ?? matches.length} 处匹配'
                  '${_searchMatchMode == 'all'
                      ? '（全部命中）'
                      : _searchMatchMode == 'partial'
                      ? '（按命中词数优先）'
                      : ''}'
                  '，展示 ${matches.length} 处',
                ),
              ),
              TextButton(
                onPressed: idle ? () => setState(_clearSearch) : null,
                child: const Text('返回正文'),
              ),
            ],
          ),
          for (var i = 0; i < matches.length; i++)
            Card(
              key: Key('library-search-match-$i'),
              margin: EdgeInsets.zero,
              elevation: 0,
              color: appColors.card,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
                side: BorderSide(color: appColors.hairline),
              ),
              child: ListTile(
                title: Text(
                  '第 ${matches[i]['line'] as int? ?? 1} 行'
                  '${matches[i]['matchedTerms'] is List ? ' · 命中 ${(matches[i]['matchedTerms'] as List).join('、')}' : ''}',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: appColors.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  matches[i]['excerpt'] as String? ?? '',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: appColors.textSecondary,
                  ),
                ),
                onTap: idle
                    ? () => _work(
                        (_) => matches[i]['line'] is int && !isLegacy
                            ? _loadText(startLine: matches[i]['line'] as int)
                            : _loadText(
                                offset: matches[i]['offset'] as int? ?? 0,
                              ),
                      )
                    : null,
              ),
            ),
          if (_searchNextOffset != null && _activeSearchQuery != null)
            Align(
              alignment: Alignment.center,
              child: OutlinedButton(
                key: const Key('library-search-load-more'),
                onPressed: idle
                    ? () => _work(
                        (_) => _runSearch(
                          _activeSearchQuery!,
                          offset: _searchNextOffset!,
                          append: true,
                        ),
                      )
                    : null,
                child: const Text('加载更多匹配'),
              ),
            ),
        ],
        if (_isPaged) ...[
          if (_info!['kind'] != 'image')
            DecoratedBox(
              decoration: BoxDecoration(
                color: appColors.card,
                borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
                border: Border.all(color: appColors.hairline),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppMetrics.spaceSm,
                  vertical: AppMetrics.spaceXs,
                ),
                child: Wrap(
                  spacing: AppMetrics.spaceSm,
                  runSpacing: AppMetrics.spaceXs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: '上一页',
                          icon: const Icon(Icons.chevron_left),
                          onPressed: idle && matches == null && _position > 0
                              ? () => _work((_) => _loadPage(_position - 1))
                              : null,
                        ),
                        Text(
                          '第 $page 页 / $pageCount',
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(fontWeight: FontWeight.w500),
                        ),
                        IconButton(
                          tooltip: '下一页',
                          icon: const Icon(Icons.chevron_right),
                          onPressed:
                              idle &&
                                  matches == null &&
                                  _part?['nextOffset'] is int
                              ? () => _work(
                                  (_) => _loadPage(_part!['nextOffset'] as int),
                                )
                              : null,
                        ),
                      ],
                    ),
                    if (pagedText != null && pagedText.isNotEmpty)
                      TextButton.icon(
                        onPressed: () async {
                          await Clipboard.setData(
                            ClipboardData(text: pagedText),
                          );
                          if (!context.mounted) return;
                          showAppNotice(context, '已复制本页文字');
                        },
                        icon: const Icon(
                          Icons.copy_rounded,
                          size: AppMetrics.iconSm,
                        ),
                        label: const Text('复制本页'),
                      ),
                  ],
                ),
              ),
            ),
          if (matches == null && _part?['message'] is String)
            Text(
              _part!['message'] as String,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: appColors.warning),
            ),
          if (matches == null)
            LayoutBuilder(
              builder: (context, box) {
                final hasPreview = _preview != null;
                final previewCard = hasPreview
                    ? DecoratedBox(
                        decoration: BoxDecoration(
                          color: appColors.card,
                          borderRadius: BorderRadius.circular(
                            AppMetrics.radiusMd,
                          ),
                          border: Border.all(color: appColors.hairline),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(
                            AppMetrics.radiusMd,
                          ),
                          child: InteractiveViewer(
                            minScale: 0.5,
                            maxScale: 4.0,
                            child: Image.memory(_preview!, fit: BoxFit.contain),
                          ),
                        ),
                      )
                    : null;
                final textCard = pagedText != null
                    ? DecoratedBox(
                        decoration: BoxDecoration(
                          color: appColors.card,
                          borderRadius: BorderRadius.circular(
                            AppMetrics.radiusMd,
                          ),
                          border: Border.all(color: appColors.hairline),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(AppMetrics.spaceMd),
                          child: pagedText.isEmpty
                              ? Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _info!['kind'] == 'image'
                                          ? '尚未提取图片文字，点击下方按钮可进行本机离线 OCR 识别。'
                                          : '当前页没有内嵌文字层（可能是扫描页或图片页）。',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium
                                          ?.copyWith(
                                            color: appColors.textSecondary,
                                          ),
                                    ),
                                    if (original) ...[
                                      const SizedBox(
                                        height: AppMetrics.spaceSm,
                                      ),
                                      Wrap(
                                        spacing: AppMetrics.spaceSm,
                                        runSpacing: AppMetrics.spaceXs,
                                        children: [
                                          if (!hasPreview)
                                            OutlinedButton.icon(
                                              style: _uniformButtonStyle(),
                                              onPressed: idle
                                                  ? () => _work((_) async {
                                                      _preview = await _library
                                                          .previewPage(
                                                            _id,
                                                            page,
                                                          );
                                                    })
                                                  : null,
                                              icon: const Icon(
                                                Icons.visibility_outlined,
                                                size: AppMetrics.iconSm,
                                              ),
                                              label: const Text('查看原页'),
                                            ),
                                          OutlinedButton.icon(
                                            style: _uniformButtonStyle(),
                                            onPressed: idle
                                                ? () => _work((token) async {
                                                    _part = await _library
                                                        .processPage(
                                                          _id,
                                                          page,
                                                          PlanningPageMethod
                                                              .ocr,
                                                          token,
                                                        );
                                                    _info = await _library
                                                        .describe(_id);
                                                  })
                                                : null,
                                            icon: const Icon(
                                              Icons.document_scanner_outlined,
                                              size: AppMetrics.iconSm,
                                            ),
                                            label: const Text('本机 OCR 识别本页'),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ],
                                )
                              : SelectableText(
                                  pagedText,
                                  style: Theme.of(context).textTheme.bodyMedium
                                      ?.copyWith(height: 1.65),
                                ),
                        ),
                      )
                    : null;

                if (previewCard != null &&
                    textCard != null &&
                    box.maxWidth >= 860) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: previewCard),
                      const SizedBox(width: AppMetrics.spaceMd),
                      Expanded(child: textCard),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ?previewCard,
                    if (previewCard != null && textCard != null)
                      const SizedBox(height: AppMetrics.spaceSm),
                    ?textCard,
                  ],
                );
              },
            ),
        ] else if (matches == null) ...[
          if (_part?['message'] is String) Text(_part!['message'] as String),
          if (_loadedStartLine > 1 && !isLegacy)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: idle
                    ? () => _work((_) => _loadText(startLine: 1))
                    : null,
                child: const Text('回到开头'),
              ),
            ),
          if (_part != null &&
              original &&
              isHtmlLibraryFile(_info?['extension'] as String?, widget.title))
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonalIcon(
                key: const Key('library-reader-html-preview'),
                onPressed: idle
                    ? () => unawaited(
                        openPlanningHtmlPreview(
                          context,
                          library: _library,
                          fileId: _id,
                          title: widget.title,
                        ),
                      )
                    : null,
                icon: const Icon(Icons.web_outlined),
                label: const Text('预览网页效果'),
              ),
            ),
          if (_editingText && _editController != null)
            Card(
              margin: EdgeInsets.zero,
              elevation: 0,
              color: appColors.card,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
                side: BorderSide(color: appColors.hairline),
              ),
              child: Padding(
                padding: const EdgeInsets.all(AppMetrics.spaceMd),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      key: const Key('library-reader-edit-field'),
                      controller: _editController,
                      minLines: 12,
                      maxLines: 30,
                      style: Theme.of(
                        context,
                      ).textTheme.bodyMedium?.copyWith(fontFamily: 'monospace'),
                      decoration: const InputDecoration(
                        labelText: '编辑文本内容',
                        alignLabelWithHint: true,
                      ),
                    ),
                    const SizedBox(height: AppMetrics.spaceSm),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: idle ? _cancelEdit : null,
                          child: const Text('取消'),
                        ),
                        const SizedBox(width: AppMetrics.spaceSm),
                        FilledButton(
                          key: const Key('library-reader-edit-save'),
                          onPressed: idle ? () => unawaited(_saveEdit()) : null,
                          child: const Text('保存'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            )
          else if (_part != null)
            LibraryTextPreviewCard(
              text: _continuousText,
              title: widget.title,
              isCode: _isCode,
              extension: _info?['extension'] as String?,
              startLine: _loadedStartLine,
              endLine: _loadedEndLine > 0 ? _loadedEndLine : null,
              totalLines: lines,
            ),
          if (_hasMoreText &&
              !isLegacy &&
              (_nextStartLine != null || _nextStartChar != null))
            Align(
              alignment: Alignment.center,
              child: OutlinedButton(
                key: const Key('library-text-load-more'),
                onPressed: idle
                    ? () => _work(
                        (_) => _loadText(
                          startLine: _nextStartLine,
                          startChar: _nextStartChar,
                          append: true,
                        ),
                      )
                    : null,
                child: Text(
                  '继续加载后续内容（已显示 $_loadedStartLine–$_loadedEndLine 行'
                  '${lines != null ? ' / 共 $lines 行' : ''}）',
                ),
              ),
            ),
          if (isLegacy && _part?['nextOffset'] is int)
            Align(
              alignment: Alignment.center,
              child: OutlinedButton(
                onPressed: idle
                    ? () => _work(
                        (_) => _loadText(offset: _part!['nextOffset'] as int),
                      )
                    : null,
                child: const Text('读取下一段'),
              ),
            ),
        ],
      ],
    ];

    return Scaffold(
      appBar: AppTopBar(
        title: widget.title,
        actions: [
          if (_info != null && _info!['kind'] != 'binary')
            IconButton(
              key: const Key('library-reader-jump'),
              tooltip: _isPaged ? '跳转页码' : '跳转行号',
              icon: const Icon(Icons.my_location_outlined),
              onPressed: idle ? () => unawaited(_jumpToTarget()) : null,
            ),
          if (_isPaged && widget.onInspectPage != null && original)
            IconButton(
              key: const Key('library-reader-vision'),
              tooltip: '视觉解读当前页',
              icon: const Icon(Icons.visibility_outlined),
              onPressed: idle
                  ? () => _work((token) async {
                      await _library.processPage(
                        _id,
                        _position + 1,
                        PlanningPageMethod.vision,
                        token,
                        vision: widget.onInspectPage,
                      );
                      await _loadPage(_position);
                    })
                  : null,
            ),
          if (original && _info?['writable'] == true && !_editingText)
            IconButton(
              key: const Key('library-reader-edit'),
              tooltip: '编辑全文',
              icon: const Icon(Icons.edit_outlined),
              onPressed: idle ? () => unawaited(_beginEdit()) : null,
            ),
          if (original &&
              isHtmlLibraryFile(_info?['extension'] as String?, widget.title))
            IconButton(
              key: const Key('library-reader-html-preview-action'),
              tooltip: '预览网页',
              icon: const Icon(Icons.web_outlined),
              onPressed: idle
                  ? () => unawaited(
                      openPlanningHtmlPreview(
                        context,
                        library: _library,
                        fileId: _id,
                        title: widget.title,
                      ),
                    )
                  : null,
            ),
          if (original)
            IconButton(
              key: const Key('library-reader-export'),
              tooltip: '下载 / 另存为',
              icon: const Icon(Icons.download_outlined),
              onPressed: idle
                  ? () => exportLibraryFileWithFeedback(context, _library, _id)
                  : null,
            ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 960) {
            final pad = AppLayout.pagePadding(context);
            final sidebarItems = <Widget>[
              if (_info != null && _info!['kind'] != 'binary')
                _buildMetaAndOcrSection(
                  context,
                  appColors,
                  idle: idle,
                  original: original,
                  page: page,
                  pageCount: pageCount,
                  lines: lines,
                  characters: characters,
                  bytes: bytes,
                  outlineTruncated: outlineTruncated,
                  processed: processed,
                  asCard: true,
                ),
              if (outlineList.isNotEmpty)
                _buildOutlineCard(
                  outlineList,
                  idle,
                  appColors,
                  alwaysExpanded: true,
                ),
              if (bookmarks.isNotEmpty)
                _buildBookmarksCard(
                  bookmarks,
                  idle,
                  appColors,
                  alwaysExpanded: true,
                ),
            ];
            final hasSidebar = sidebarItems.isNotEmpty;
            return Padding(
              padding: pad,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (hasSidebar) ...[
                    SizedBox(
                      key: const Key('library-reader-sidebar'),
                      width: 300,
                      child: ListView(
                        children: [
                          for (final item in sidebarItems)
                            Padding(
                              padding: const EdgeInsets.only(
                                bottom: AppMetrics.spaceSm,
                              ),
                              child: item,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: AppMetrics.spaceLg),
                  ],
                  Expanded(
                    child: ListView(
                      children: [
                        for (final child in [
                          ...statusChildren,
                          ...mainContentChildren,
                        ])
                          Padding(
                            padding: const EdgeInsets.only(
                              bottom: AppMetrics.spaceSm,
                            ),
                            child: child,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }

          return _LibraryBody(
            children: [
              ...statusChildren,
              if (_info != null &&
                  (_info!['kind'] != 'binary' || pageCount != null))
                _buildMetaAndOcrSection(
                  context,
                  appColors,
                  idle: idle,
                  original: original,
                  page: page,
                  pageCount: pageCount,
                  lines: lines,
                  characters: characters,
                  bytes: bytes,
                  outlineTruncated: outlineTruncated,
                  processed: processed,
                  asCard: false,
                ),
              if (outlineList.isNotEmpty)
                _buildOutlineCard(
                  outlineList,
                  idle,
                  appColors,
                  alwaysExpanded: false,
                ),
              if (bookmarks.isNotEmpty)
                _buildBookmarksCard(
                  bookmarks,
                  idle,
                  appColors,
                  alwaysExpanded: false,
                ),
              ...mainContentChildren,
            ],
          );
        },
      ),
    );
  }
}

class _CreateNoteDialog extends StatefulWidget {
  const _CreateNoteDialog();

  @override
  State<_CreateNoteDialog> createState() => _CreateNoteDialogState();
}

class _CreateNoteDialogState extends State<_CreateNoteDialog> {
  final _nameController = TextEditingController();
  final _contentController = TextEditingController();

  @override
  void dispose() {
    _nameController.dispose();
    _contentController.dispose();
    super.dispose();
  }

  void _submit() {
    if (_contentController.text.trim().isEmpty) return;
    var name = _nameController.text.trim();
    if (name.isEmpty) {
      final now = DateTime.now();
      name =
          '笔记-${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}-${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}.md';
    } else if (!name.contains('.')) {
      name = '$name.md';
    }
    Navigator.of(context).pop((name: name, content: _contentController.text));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('新建文本笔记'),
    content: SizedBox(
      width: 440,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _nameController,
            decoration: const InputDecoration(
              labelText: '文件名（可选，默认 .md）',
              hintText: '例如：项目要点.md',
            ),
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          TextField(
            controller: _contentController,
            minLines: 4,
            maxLines: 8,
            decoration: const InputDecoration(
              labelText: '正文内容',
              hintText: '写下要长期保存在资料空间的内容…',
              alignLabelWithHint: true,
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _submit, child: const Text('保存')),
    ],
  );
}

class _LibraryBody extends StatelessWidget {
  const _LibraryBody({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ListView(
    padding: AppLayout.pagePadding(context),
    children: [
      for (final child in children)
        Padding(
          padding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
          child: child,
        ),
    ],
  );
}
