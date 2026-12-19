import 'dart:async';
import 'dart:typed_data';

import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';

import '../../../application/platform/platform_ports.dart';
import '../../../application/assistant/planning_library.dart';
import '../../../application/errors/user_error_message.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/desktop_drop_overlay.dart';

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
    ),
  );
}

class PlanningLibraryWorkspace extends StatefulWidget {
  const PlanningLibraryWorkspace({
    super.key,
    required this.library,
    this.embedded = false,
    this.onReferenceFile,
  });

  final PlanningLibrary library;
  final bool embedded;
  final ValueChanged<Map<String, Object?>>? onReferenceFile;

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
  int? _next = 0;
  bool _busy = false;
  String? _failure;
  PlanningOcrStatus? _ocr;

  List<Map<String, Object?>> get _visibleFiles => [
    for (final file in _files)
      if (_category.matches(file['kind'] as String?)) file,
  ];

  @override
  void initState() {
    super.initState();
    _load();
    widget.library
        .ocrStatus()
        .then((status) {
          if (mounted) setState(() => _ocr = status);
        })
        .catchError((Object _) {});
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
      );
      if (!mounted) return;
      setState(() {
        if (first) _files.clear();
        _files.addAll((page['files'] as List).cast<Map<String, Object?>>());
        _next = page['nextOffset'] as int?;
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
    final saved = await showDialog<({String name, String content})>(
      context: context,
      builder: (_) => const _CreateNoteDialog(),
    );
    if (saved == null || !mounted) return;
    await _run(() async {
      await widget.library.saveTextFile(saved.name, saved.content);
    });
    if (mounted && _failure == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已保存「${saved.name}」到资料空间')));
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
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(parts.join('；'))));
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
        builder: (_) => _PlanningReader(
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

  Widget _buildSearchField() => TextField(
    key: const Key('library-search-input'),
    controller: _search,
    decoration: InputDecoration(
      isDense: true,
      prefixIcon: const Icon(Icons.search_rounded, size: AppMetrics.iconSm),
      hintText: '搜索文件名或格式',
      filled: true,
      fillColor: context.appColors.surfaceMuted,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
        borderSide: BorderSide(color: context.appColors.primary),
      ),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceMd,
        vertical: AppMetrics.spaceSm,
      ),
      suffixIcon: _search.text.isEmpty
          ? null
          : IconButton(
              tooltip: '清空搜索',
              icon: const Icon(Icons.close_rounded, size: AppMetrics.iconSm),
              onPressed: () {
                _search.clear();
                _query = '';
                setState(() {});
                unawaited(_load(first: true));
              },
            ),
    ),
    onChanged: _onSearchChanged,
    onSubmitted: (value) {
      _searchDebounce?.cancel();
      _query = value.trim();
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
                onSelected: (_) => setState(() => _category = category),
              ),
            ),
          ],
        ],
      ),
    );
  }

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
              if (PlatformPortsScope.maybeOf(context)?.desktopInput.supported ??
                  false)
                Text(
                  '支持拖入任意格式文件批量存入',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: appColors.textSecondary,
                  ),
                ),
            ],
          ),
          if (_ocr case final ocr?)
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceMd,
                vertical: AppMetrics.spaceXs,
              ),
              decoration: BoxDecoration(
                color: appColors.surfaceMuted,
                borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
              ),
              child: Row(
                children: [
                  Icon(
                    ocr.available
                        ? Icons.document_scanner_outlined
                        : Icons.warning_amber_outlined,
                    size: AppMetrics.iconSm,
                    color: appColors.textSecondary,
                  ),
                  const SizedBox(width: AppMetrics.spaceXs),
                  Expanded(
                    child: Text(
                      '${ocr.engine} · ${ocr.offlineReady ? '离线可用' : '待配置'}${ocr.languages.isEmpty ? '' : '（${ocr.languages.join('、')}）'}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: appColors.textSecondary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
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
                    size: 40,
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
          for (final file in visible)
            Card(
              elevation: 0,
              color: appColors.card,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
                side: BorderSide(color: appColors.hairline),
              ),
              child: ListTile(
                leading: Icon(
                  file['originalAvailable'] == false
                      ? Icons.link_off_outlined
                      : _kindIcon(file['kind'] as String?),
                ),
                title: Text(
                  file['name'] as String,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  [
                    planningFileKindLabel(file['kind'] as String?),
                    if (file['bytes'] is int)
                      formatPlanningBytes(file['bytes'] as int),
                    if (file['pages'] != null)
                      '第 ${(file['position'] as int? ?? 0) + 1} / ${file['pages']} 页'
                    else if (file['kind'] != 'binary')
                      '第 ${(file['position'] as int? ?? 0) + 1} 段'
                          '${file['parts'] is int ? ' / ${file['parts']}' : ''}',
                    if (file['originalAvailable'] == false)
                      '原件缺失（可重新关联）',
                  ].join(' · '),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.onReferenceFile != null)
                      IconButton(
                        tooltip: '引用到对话',
                        icon: const Icon(Icons.attach_file_rounded),
                        onPressed: _busy
                            ? null
                            : () => widget.onReferenceFile!(file),
                      ),
                    const Icon(Icons.chevron_right),
                  ],
                ),
                onTap: _busy ? null : () => _open(file),
              ),
            ),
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

class _PlanningReader extends StatefulWidget {
  const _PlanningReader({
    required this.library,
    required this.id,
    required this.title,
  });
  final PlanningLibrary library;
  final String id;
  final String title;

  @override
  State<_PlanningReader> createState() => _PlanningReaderState();
}

class _PlanningReaderState extends State<_PlanningReader> {
  Map<String, Object?>? _info, _part;
  String? _message;
  List<Map<String, Object?>>? _matches;
  int? _searchTotal;
  int _position = 0;
  int _checked = 0;
  int? _batchTotal;
  final _failed = <int>[];
  CancellationToken? _running;
  Uint8List? _preview;
  final _query = TextEditingController();

  PlanningLibrary get _library => widget.library;
  String get _id => widget.id;
  int? get _pages => _info?['pages'] as int?;

  @override
  void initState() {
    super.initState();
    _work((token) async {
      // 打开阅读器时先确保文本索引可用，迁移后的阅读位置与目录才是最新的。
      _info = await _library.describe(_id, ensureIndex: true, token: token);
      _position = _info!['position'] as int? ?? 0;
      if (_info!['originalAvailable'] == true ||
          _info!['parts'] != null ||
          (_info!['processedPages'] as Map).isNotEmpty) {
        await _load(_position);
      }
    });
  }

  @override
  void dispose() {
    _running?.cancel();
    _query.dispose();
    super.dispose();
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

  Future<void> _load(int position, {String? query}) async {
    final part = await _library.read(_id, position, query, token: _running);
    final searching = query != null && query.trim().isNotEmpty;
    if (searching && part['matches'] is List) {
      if (part['found'] == false) {
        _matches = null;
        _searchTotal = null;
        _message = part['message'] as String? ?? '没有找到匹配的文字';
        return;
      }
      _matches = [
        for (final match in (part['matches'] as List))
          if (match is Map) match.cast<String, Object?>(),
      ];
      _searchTotal = part['totalMatches'] as int?;
      _message = null;
      return;
    }
    if (part['found'] == false) {
      _message = part['message'] as String? ?? '没有找到匹配的文字';
      return;
    }
    _matches = null;
    _searchTotal = null;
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

  VoidCallback? _outlineTap(Map<String, Object?> entry, bool idle) {
    if (!idle) return null;
    final pageNumber = entry['page'];
    if (pageNumber is int) {
      return () => _work((_) => _load(pageNumber - 1));
    }
    final offset = entry['offset'];
    if (offset is int) {
      return () => _work((_) => _load(offset));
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除资料库副本'),
        content: Text('将删除「${widget.title}」的副本、解析结果和阅读位置。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _work((_) async {
      await _library.delete(_id, widget.title);
      if (mounted) Navigator.pop(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final idle = _running == null;
    final original = _info?['originalAvailable'] == true;
    final page = _position + 1;
    final text = _part?['text'] as String?;
    final outline = (_info?['outline'] as List? ?? const []).whereType<Map<String, Object?>>();
    final refs = (_info?['references'] as List? ?? const []).whereType<Map<String, Object?>>();
    final processed = _info?['processedPages'] as Map? ?? const {};
    final pageCount = _pages;
    final parts = _info?['parts'] as int?;
    final characters = _info?['characters'] as int?;
    final lines = _info?['lines'] as int?;
    final outlineTruncated = _info?['outlineTruncated'] == true;
    final matches = _matches;
    final searchTotal = _searchTotal;
    return Scaffold(
      appBar: AppTopBar(title: widget.title),
      body: _LibraryBody(
        children: [
          if (_info != null)
            Text(
              original
                  ? '本机原件可用'
                  : '原件缺失 · 已缓存的识别文字仍可浏览，但无法核对原页，请重新关联同版本文件',
            ),
          if (!original && _info != null)
            TextButton(
              onPressed: idle
                  ? () => _work((_) async {
                      if (await _library.relink(_id)) {
                        _info = await _library.describe(_id);
                        await _load(_position);
                      }
                    })
                  : null,
              child: const Text('重新关联原件'),
            ),
          if (!idle)
            LinearProgressIndicator(
              value: _batchTotal == null ? null : _checked / _batchTotal!,
            ),
          if (_batchTotal != null) Text('已检查 $_checked / $_batchTotal 页'),
          if (_message != null) Text(_message!),
          if (_info != null)
            Wrap(
              spacing: AppMetrics.spaceSm,
              runSpacing: AppMetrics.spaceXs,
              children: [
                FilledButton.icon(
                  onPressed: idle
                      ? () => Navigator.pop(context, {
                          ..._info!,
                          'position': _position,
                        })
                      : null,
                  icon: const Icon(Icons.attach_file),
                  label: const Text('引用到会话'),
                ),
                if (_part != null)
                  OutlinedButton(
                    onPressed: idle
                        ? () => _work((_) async {
                            await _library.mark(
                              _id,
                              _position,
                              label: pageCount == null
                                  ? '段 $page'
                                  : '第 $page 页',
                            );
                            _info = await _library.describe(_id);
                          })
                        : null,
                    child: const Text('添加书签'),
                  ),
                TextButton(
                  onPressed: idle ? _delete : null,
                  child: const Text('删除资料'),
                ),
                if (!idle)
                  TextButton(
                    onPressed: () => _running?.cancel(),
                    child: const Text('停止处理'),
                  ),
              ],
            ),
          if (pageCount != null) ...[
            Builder(
              builder: (_) {
                final textCount = (processed['text'] as List?)?.length ?? 0;
                final ocrCount = (processed['ocr'] as List?)?.length ?? 0;
                final visionCount = (processed['vision'] as List?)?.length ?? 0;
                final readCount = (_info?['readPages'] as List?)?.length ?? 0;
                final failedMap =
                    _info?['failedPages'] as Map? ?? const {};
                final processedUnion = <int>{
                  for (final k in ['text', 'ocr', 'vision'])
                    for (final p in (processed[k] as List? ?? const []))
                      if (p is int) p,
                };
                final unreadCount = (pageCount - processedUnion.length).clamp(0, pageCount);
                return Text(
                  '共 $pageCount 页 · 已阅读 $readCount 页 · 未处理 $unreadCount 页\n'
                  '文字层 $textCount 页 · OCR $ocrCount 页 · 视觉 $visionCount 页'
                  '${failedMap.isEmpty ? '' : ' · 失败 ${failedMap.length} 页'}',
                );
              },
            ),
            Wrap(
              spacing: AppMetrics.spaceSm,
              children: [
                OutlinedButton(
                  onPressed: idle && original
                      ? () => _work(
                          (token) => _processBook(token, onlyFailed: false),
                        )
                      : null,
                  child: const Text('解析全书 · 自动续传'),
                ),
                if (_failed.isNotEmpty ||
                    (_info?['failedPages'] as Map? ?? const {}).isNotEmpty)
                  OutlinedButton(
                    onPressed: idle && original
                        ? () => _work(
                            (token) => _processBook(token, onlyFailed: true),
                          )
                        : null,
                    child: const Text('重试失败页'),
                  ),
                OutlinedButton(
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
                  child: const Text('本机 OCR'),
                ),
                OutlinedButton(
                  onPressed: idle && original
                      ? () => _work((_) async {
                          _preview = _preview == null
                              ? await _library.previewPage(_id, page)
                              : null;
                        })
                      : null,
                  child: Text(_preview == null ? '查看原页' : '收起原页'),
                ),
              ],
            ),
          ],
          if (outline.isNotEmpty)
            ExpansionTile(
              title: const Text('目录'),
              children: [
                for (final entry in outline)
                  ListTile(
                    title: Text(
                      '${'  ' * (entry['depth'] as int? ?? 0)}${entry['title']}',
                    ),
                    subtitle: entry['page'] is int
                        ? Text('第 ${entry['page']} 页')
                        : entry['offset'] is int
                        ? Text(
                            '第 ${(entry['offset'] as int) + 1} 段'
                            '${entry['line'] is int ? ' · 第 ${entry['line']} 行' : ''}',
                          )
                        : null,
                    onTap: _outlineTap(entry, idle),
                  ),
              ],
            ),
          if (refs.any((ref) => ref['label'] != null))
            ExpansionTile(
              title: const Text('书签'),
              children: [
                for (final ref in refs.where((ref) => ref['label'] != null))
                  ListTile(
                    title: Text(ref['label'] as String),
                    onTap: idle
                        ? () => _work((_) => _load(ref['position'] as int))
                        : null,
                  ),
              ],
            ),
          if (_info != null && _info!['kind'] == 'binary')
            Card(
              child: ListTile(
                leading: const Icon(Icons.insert_drive_file_outlined),
                title: Text(
                  '${planningFileKindLabel('binary')} · '
                  '${(_info!['extension'] as String? ?? '').isEmpty ? '无扩展名' : '.${_info!['extension']}'}',
                ),
                subtitle: Text(
                  '大小：${_info!['bytes'] is int ? formatPlanningBytes(_info!['bytes'] as int) : '未知'}\n'
                  '原件已安全保存在个人资料库工作空间。点击「引用到会话」后，可让规划助手委派开发模式解析或转换此文件。',
                ),
              ),
            ),
          if (_info != null && _info!['kind'] != 'binary') ...[
          if (pageCount == null && parts != null)
            Text(
              '共 $parts 段'
              '${lines != null ? ' · $lines 行' : ''}'
              '${characters != null ? ' · $characters 字' : ''}'
              '${outlineTruncated ? ' · 目录已截断' : ''}',
            ),
          TextField(
            controller: _query,
            enabled: idle,
            decoration: InputDecoration(
              labelText: pageCount == null ? '查找正文（空格分隔多个关键词）' : '检索已处理页',
              suffixIcon: IconButton(
                tooltip: '查找',
                icon: const Icon(Icons.search_rounded),
                onPressed: idle
                    ? () => _work((_) => _load(0, query: _query.text))
                    : null,
              ),
            ),
            onSubmitted: (text) => _work((_) => _load(0, query: text)),
          ),
          if (matches != null) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    '找到 ${searchTotal ?? matches.length} 处匹配，展示 ${matches.length} 处',
                  ),
                ),
                TextButton(
                  onPressed: idle
                      ? () => setState(() {
                          _matches = null;
                          _searchTotal = null;
                        })
                      : null,
                  child: const Text('返回正文'),
                ),
              ],
            ),
            for (var i = 0; i < matches.length; i++)
              Card(
                key: Key('library-search-match-$i'),
                child: ListTile(
                  title: Text(
                    '第 ${matches[i]['line'] as int? ?? 1} 行 · '
                    '第 ${((matches[i]['offset'] as int?) ?? 0) + 1} 段',
                  ),
                  subtitle: Text(matches[i]['excerpt'] as String? ?? ''),
                  onTap: idle && matches[i]['offset'] is int
                      ? () => _work(
                          (_) => _load(matches[i]['offset'] as int),
                        )
                      : null,
                ),
              ),
          ],
          Row(
            children: [
              IconButton(
                tooltip: '上一段或页',
                icon: const Icon(Icons.chevron_left),
                onPressed: idle && matches == null && _position > 0
                    ? () => _work((_) => _load(_position - 1))
                    : null,
              ),
              Text(
                pageCount == null
                    ? '第 $page 段${parts != null ? ' / $parts' : ''}'
                    : '第 $page 页',
              ),
              IconButton(
                tooltip: '下一段或页',
                icon: const Icon(Icons.chevron_right),
                onPressed: idle && matches == null && _part?['nextOffset'] is int
                    ? () => _work((_) => _load(_part!['nextOffset'] as int))
                    : null,
              ),
            ],
          ),
          if (matches == null && _preview != null)
            InteractiveViewer(child: Image.memory(_preview!)),
          if (matches == null && _part?['message'] is String)
            Text(_part!['message'] as String),
          if (matches == null && text != null)
            SelectableText(text.isEmpty ? '此处没有可读文字' : text),
          ],
        ],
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
  Widget build(BuildContext context) => PageContentFrame(
    maxWidth: AppLayout.settingsMaxWidth,
    child: ListView(
      padding: AppLayout.pagePadding(context),
      children: [
        for (final child in children)
          Padding(
            padding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
            child: child,
          ),
      ],
    ),
  );
}
